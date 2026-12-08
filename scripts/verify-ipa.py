#!/usr/bin/env python3
"""Verify a locally Xcode-exported iOS device-test IPA (not arbitrary downloads)."""
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

NE = 'com.apple.developer.networking.networkextension'
GROUPS = 'com.apple.security.application-groups'
TEAM = 'com.apple.developer.team-identifier'
APP_ID = 'application-identifier'

def require(condition, message):
    if not condition:
        raise ValueError(message)

def run(*args, cwd=None):
    return subprocess.run(args, cwd=cwd, check=True, stdout=subprocess.PIPE).stdout

def inspect(bundle, bundle_id, group, team, method):
    info = plistlib.loads((bundle / 'Info.plist').read_bytes())
    require(info.get('CFBundleIdentifier') == bundle_id, f'{bundle.name}: Bundle ID 不符')
    require(info.get('CloudPanAppGroup') == group, f'{bundle.name}: Info.plist 的 App Group 不符')
    require(info.get('MinimumOSVersion') in {'16.0', '16.0.0'}, f'{bundle.name}: 部署目标不是 iOS 16.0')
    if bundle.suffix == '.appex':
        require(info.get('NSExtension', {}).get('NSExtensionPointIdentifier') == 'com.apple.networkextension.packet-tunnel', '扩展类型不符')
    run('codesign', '--verify', '--strict', str(bundle))
    signed = plistlib.loads(run('codesign', '-d', '--entitlements', '-', str(bundle)))
    profile = plistlib.loads(run('security', 'cms', '-D', '-i', str(bundle / 'embedded.mobileprovision')))
    provisioned = profile.get('Entitlements', {})
    require(team in profile.get('TeamIdentifier', []) and signed.get(TEAM) == team, f'{bundle.name}: 开发团队不符')
    prefixes = profile.get('ApplicationIdentifierPrefix', [])
    require(provisioned.get(APP_ID) == signed.get(APP_ID) and signed.get(APP_ID) in {f'{prefix}.{bundle_id}' for prefix in prefixes}, f'{bundle.name}: 需要匹配的显式 App ID')
    for label, ent in [('签名', signed), ('描述文件', provisioned)]:
        require('packet-tunnel-provider' in ent.get(NE, []), f'{bundle.name}: {label}缺少 Packet Tunnel')
        require(group in ent.get(GROUPS, []), f'{bundle.name}: {label}缺少指定 App Group')
    expiry = profile.get('ExpirationDate')
    require(isinstance(expiry, datetime) and expiry.replace(tzinfo=timezone.utc) > datetime.now(timezone.utc), f'{bundle.name}: 描述文件无有效期限或已过期')
    devices = set(profile.get('ProvisionedDevices', []))
    require(devices and not profile.get('ProvisionsAllDevices'), f'{bundle.name}: 需要带设备列表的描述文件')
    require(bool(provisioned.get('get-task-allow')) == (method == 'debugging'), f'{bundle.name}: 描述文件类型不符')
    with tempfile.TemporaryDirectory() as certdir:
        run('codesign', '-d', '--extract-certificates', str(bundle), cwd=certdir)
        leaf = Path(certdir, 'codesign0').read_bytes()
        require(leaf in profile.get('DeveloperCertificates', []), f'{bundle.name}: 签名证书不在描述文件中')
    print(f'{bundle.name}: 签名、描述文件、Network Extensions 和 App Group 一致。')
    return devices

def main():
    if len(sys.argv) != 7:
        raise ValueError('用法：verify-ipa.py IPA HOST_ID EXT_ID APP_GROUP TEAM METHOD')
    ipa, host, ext, group, team, method = sys.argv[1:]
    require(sys.platform == 'darwin', '签名验证需要 macOS')
    require(ext.startswith(host + '.'), '扩展 ID 不从属于宿主 ID')
    require(method in {'debugging', 'release-testing'}, '不支持的导出方式')
    with tempfile.TemporaryDirectory(prefix='cloudpan-verify-') as tmp:
        run('ditto', '-x', '-k', str(Path(ipa).resolve()), tmp)
        apps = list(Path(tmp, 'Payload').glob('*.app'))
        require(len(apps) == 1 and apps[0].name == 'CloudPanDirect.app', '宿主 App 缺失或 IPA 结构不符')
        app = apps[0]
        tunnel = app / 'PlugIns' / 'CloudPanDirectTunnel.appex'
        require(tunnel.is_dir(), '缺少内嵌 Packet Tunnel 扩展')
        run('codesign', '--verify', '--deep', '--strict', str(app))
        allowed = inspect(app, host, group, team, method) & inspect(tunnel, ext, group, team, method)
        require(allowed, '两份描述文件没有共同登记设备')
        print(f'IPA 签名校验通过；两份描述文件共同登记 {len(allowed)} 台设备。')

if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError, plistlib.InvalidFileException) as e:
        raise SystemExit(f'IPA 验收失败：{e}')

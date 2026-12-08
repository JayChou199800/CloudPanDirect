#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
用法：bash scripts/build-ipa.sh
在 macOS + Xcode 16.4 或更新版运行。需提前登录 Xcode 开发团队并安装签名证书。
环境变量：
  DEVELOPMENT_TEAM   必填，Apple Developer Team ID
  APP_BUNDLE_ID      必填，团队持有的宿主 Bundle ID
  APP_GROUP          必填，宿主与扩展共用的已注册 App Group
  EXT_BUNDLE_ID      可选，默认 $APP_BUNDLE_ID.tunnel
  PROFILE_APP        可选，已安装的宿主描述文件 UUID；和 PROFILE_EXT 一起设置时使用手动签名
  PROFILE_EXT        可选，已安装的扩展描述文件 UUID
  EXPORT_METHOD      debugging（默认）或 release-testing（Ad Hoc）
  OUTPUT_DIR         输出根目录，默认 ./dist；每次使用独立子目录
EOF
}

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
if [ "${1:-}" = --help ] || [ "${1:-}" = -h ]; then usage; exit 0; fi
[ "$#" -eq 0 ] || die '不接受命令行签名参数或 --unsigned，请看 --help。'
[ "$(uname -s)" = Darwin ] && command -v xcodebuild >/dev/null || die '需要 macOS + Xcode；没有生成 IPA。'
command -v python3 >/dev/null || die '未找到 python3。'
: "${DEVELOPMENT_TEAM:?缺少 DEVELOPMENT_TEAM}" "${APP_BUNDLE_ID:?缺少 APP_BUNDLE_ID}" "${APP_GROUP:?缺少 APP_GROUP}"
[[ "$DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ ]] || die 'Team ID 格式错误。'
EXT_BUNDLE_ID=${EXT_BUNDLE_ID:-$APP_BUNDLE_ID.tunnel}
for id in "$APP_BUNDLE_ID" "$EXT_BUNDLE_ID" "$APP_GROUP"; do
  [[ "$id" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || die "标识格式错误：$id"
done
[[ "$EXT_BUNDLE_ID" == "$APP_BUNDLE_ID".* ]] || die '扩展 Bundle ID 须以宿主 Bundle ID 加点号开头。'
[[ "$APP_GROUP" == group.* ]] || die 'iOS App Group 须以 group. 开头。'
mode=${EXPORT_METHOD:-debugging}
case "$mode" in
  debugging) cert='Apple Development' ;;
  release-testing) cert='Apple Distribution' ;;
  *) die '导出方式只接受 debugging 或 release-testing。' ;;
esac
style=automatic
xcode_args=(CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates)
if [ -n "${PROFILE_APP:-}${PROFILE_EXT:-}" ]; then
  for profile in "${PROFILE_APP:-}" "${PROFILE_EXT:-}"; do
    [[ "$profile" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]] || die '手动签名需要两份已安装描述文件的 UUID。'
  done
  style=manual
  xcode_args=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$cert" "PROFILE_APP=$PROFILE_APP" "PROFILE_EXT=$PROFILE_EXT")
fi
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
out=${OUTPUT_DIR:-$root/dist}
mkdir -p "$out"
out=$(cd "$out" && pwd)
work=$(mktemp -d "$out/CloudPanDirect.XXXXXXXX")
staging=$(mktemp -d "${TMPDIR:-/tmp}/cloudpan-build.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT

xcodebuild -version
bash "$root/tests/RuleRegression/run.sh"
python3 - "$staging/options.plist" "$mode" "$style" "$DEVELOPMENT_TEAM" "$APP_BUNDLE_ID" "$EXT_BUNDLE_ID" "${PROFILE_APP:-}" "${PROFILE_EXT:-}" "$cert" <<'PY'
import plistlib, sys
path, method, style, team, host, ext, host_profile, ext_profile, cert = sys.argv[1:]
options = dict(method=method, signingStyle=style, teamID=team, destination='export')
if style == 'manual':
    options.update(signingCertificate=cert, provisioningProfiles={host: host_profile, ext: ext_profile})
with open(path, 'wb') as f:
    plistlib.dump(options, f)
PY
xcodebuild archive -project "$root/CloudPanDirect.xcodeproj" -scheme CloudPanDirect \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$staging/DerivedData" -archivePath "$staging/CloudPanDirect.xcarchive" \
  "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" "CLOUDPAN_APP_BUNDLE_ID=$APP_BUNDLE_ID" \
  "CLOUDPAN_TUNNEL_BUNDLE_ID=$EXT_BUNDLE_ID" "CLOUDPAN_APP_GROUP=$APP_GROUP" "${xcode_args[@]}"
export_args=()
if [ "$style" = automatic ]; then export_args=(-allowProvisioningUpdates); fi
xcodebuild -exportArchive -archivePath "$staging/CloudPanDirect.xcarchive" \
  -exportPath "$staging/export" -exportOptionsPlist "$staging/options.plist" ${export_args[@]+"${export_args[@]}"}
shopt -s nullglob
ipas=("$staging/export/"*.ipa)
[ "${#ipas[@]}" -eq 1 ] || die '期望 Xcode 恰好导出一个 IPA。'
python3 "$root/scripts/verify-ipa.py" "${ipas[0]}" "$APP_BUNDLE_ID" "$EXT_BUNDLE_ID" "$APP_GROUP" "$DEVELOPMENT_TEAM" "$mode"
cp -- "${ipas[0]}" "$work/CloudPanDirect.ipa"
shasum -a 256 "$work/CloudPanDirect.ipa"
printf '签名 IPA：%s/CloudPanDirect.ipa\n' "$work"
if [ -n "${GITHUB_OUTPUT:-}" ]; then printf 'ipa=%s/CloudPanDirect.ipa\n' "$work" >> "$GITHUB_OUTPUT"; fi

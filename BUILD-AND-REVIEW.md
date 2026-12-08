# CloudPanDirect v102 · iOS 16 VPN 修复

## 原因与处理

- 原宿主 `App/CloudPanDirect.entitlements` 只有 App Groups，只有扩展声明 `packet-tunnel-provider`。此补丁给两端都声明该能力；这不能替代 Apple 签名及描述文件的授权。
- 原码在初始化刷新时读不到已有配置便立即创建并保存，用户点击连接后又保存一次。现改为初始化只读；连接时验证内嵌扩展，显式读取、保存、重新加载，再启动。任何一步失败都会保留步骤、系统错误域和错误码。`NEVPNErrorDomain / 5` 是配置读写失败，不等于用户拒绝授权。
- 原 App Group 容器缓存时间初始化为遥远的未来，冷启动时会直接返回缓存中的 `nil`，跳过系统的容器查询。已修复首次查询，并统一两端的 App Group 构建配置。实际读取仍由 iOS 校验权限。
- 最低部署目标保持 `iOS 16.0`。这份修复不改变系统信任、权限判定或 VPN 授权流程。

## 在 Mac 上生成安装 IPA

1. 安装 Xcode 16.4 或更新版，登录拥有 Network Extensions 能力的 Apple Developer 团队。在开发者后台注册你有权使用的**两个显式** Bundle ID（扩展必须从属于宿主，例如 `com.yourteam.cloudpandirect.tunnel`）。两者都启用 Network Extensions / Packet Tunnel，同绑一个已注册的 App Group。用实体设备测试时把 iPhone 注册进团队。
2. 在源码根目录填写团队真实标识并构建：

   ```bash
   DEVELOPMENT_TEAM=ABCDE12345 \
   APP_BUNDLE_ID=com.yourteam.cloudpandirect \
   APP_GROUP=group.com.yourteam.cloudpandirect \
   bash scripts/build-ipa.sh
   ```

   默认导出 `debugging`。手动签名时先在 Mac 安装证书和两份同类型的描述文件，把两份 UUID 分别设为 `PROFILE_APP` 和 `PROFILE_EXT`；签名用的标识要匹配上述团队和 Bundle ID。Ad Hoc 设备测试使用 `EXPORT_METHOD=release-testing` 及相应分发证书/描述文件。可通过 `EXT_BUNDLE_ID` 指定另一个属于宿主命名空间的扩展 ID。
3. 回归测试及签名验收成功后，输出路径为 `dist/CloudPanDirect.<随机值>/CloudPanDirect.ipa`。验收检查两端的 Bundle ID、最低系统版本、描述文件、实际签名能力、团队、证书和共同登记设备。仅在已登记的 iPhone 上安装；首次测试使用新的 Bundle ID 或确认没有该应用既有的 VPN 配置。在应用点连接、同意系统授权，验证 VPN 连接状态及扩展日志。再验证拒绝授权、超时、快速启停以及断开后恢复网络的行为。

### GitHub Actions

Push/PR 只编译两个目标并跑回归，不产安装文件。手动运行 **Build IPA** 才进入 `ios-signing` 环境。建议为该环境设置审批与可信分支限制。配置变量 `DEVELOPMENT_TEAM`、`APP_BUNDLE_ID`、`APP_GROUP`（可选 `EXT_BUNDLE_ID`），以及 Secrets `BUILD_CERTIFICATE_BASE64`、`P12_PASSWORD`、`PROVISIONING_PROFILE_APP_BASE64`、`PROVISIONING_PROFILE_EXT_BASE64`。证书与描述文件必须对应所选导出方式。仅上传验签通过的那一个文件。旧版 docs 下的未签名流程、旧 Bundle ID 与本版不适用；以此页为准。不要把签名私钥发到聊天或提交进仓库。

## 审查和验证范围

- 静态审查覆盖宿主/SwiftUI、Packet Tunnel 与共享代理、项目配置和打包脚本，重点看系统权限、iOS 16 API、启动失败、并发、端口及隐私。
- 另外修复：UI 不再把「正在连接」显示为已接管；首次授权不等待外部延迟测试。隧道在本地监听失败、网络设置超时或缺失有效下发配置时返回失败，拒绝迟到的启动回调。默认不运行扩展外部探测。非法网关端口不再回绕或触发整数转换崩溃。请求头处理增加边界检查，源站转发剥离代理认证头，日志不再输出配置中的网关认证标识。
- 当前环境是 Linux，没有 Xcode、Apple iOS SDK、相应签名材料或 iOS 16 真机。可做静态检查，不能替代 Xcode 类型检查、签名导出或真机测试。没有生成新 IPA。
- 尚未关闭的发布风险：用户态 TCP 字节与流量队列的全局预算；跨进程诊断日志清除和导出生命周期；部分子弹层在 SwiftUI 中的呈现及无障碍尺寸；路由诊断仍不是全设备覆盖证明（如 IPv6 与单独 DNS 路径）。不应把本次静态通过当作生产验收。

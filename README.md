# ProxyIt

<img src="Resources/Brand/AppIcon-1024.png" width="128" height="128" alt="ProxyIt 应用图标">

轻量的 macOS 原生应用代理启动器。常驻菜单栏，为 ChatGPT、Antigravity 与系统终端管理代理 Profile，一键启动或重启。

- **菜单栏常驻**：无 Dock 图标，点击一键启动/安全重启应用（运行中弹窗确认，先正常退出再重启），或打开预置好代理环境变量的新系统终端窗口。
- **灵活的 Profile 策略**：支持全局默认 Profile、在设置中为单个应用或终端固定专属 Profile，也可在菜单「指定 Profile 启动」中临时选用其他 Profile 启动一次。
- **独立纯原生**：不修改系统代理，不安装后台服务，配置保存在本机 `~/Library/Application Support/ProxyIt/config.json`。

## 安装与使用

1. 前往 [Releases](https://github.com/nch14/ProxyIt/releases) 下载适用于 Apple Silicon（macOS 13+）的 `.dmg` 安装包。
2. 打开 `.dmg`，将 `ProxyIt.app` 拖入 `/Applications` 后启动。
3. 点击菜单栏图标 →「配置…」：
   - **Profiles**：添加、复制或编辑代理 Profile（支持 HTTP / HTTPS / SOCKS5 与绕过列表，HTTPS 留空时回退 HTTP；暂不支持代理认证）。
   - **应用**：可为 ChatGPT、Antigravity 与终端指定各自的默认 Profile，或留空跟随全局默认；路径留空时自动查找 `/Applications` 与 `~/Applications`。
4. 回到菜单栏即可直接启动/重启目标应用，或点击「打开终端」打开已预置代理变量的新窗口；存在多个 Profile 时，可通过「指定 Profile 启动」临时指定某次启动使用的 Profile。

> ProxyIt 负责将代理环境变量与 Chromium 启动参数注入所启动的应用进程，自身不提供代理节点。

## 从源码构建与打包

要求 macOS 13+ 与 Xcode / Command Line Tools（Swift 5.9+）。

```sh
# 运行测试
./scripts/swift.sh test

# 构建本地应用包（默认 arm64 + ad-hoc 签名）
./scripts/build-app.sh

# 同时生成 .dmg 安装包
./scripts/build-app.sh --dmg
```

使用 Developer ID 证书签名并提交公证：

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
./scripts/build-app.sh --dmg
```

需要重新生成图标与品牌资源时可运行 `./scripts/generate-brand.sh`（或设置 `REGENERATE_BRAND=1`）。

## 许可协议

基于 [MIT License](LICENSE) 开源。ProxyIt 为独立项目，与 OpenAI、Google 无隶属关系。

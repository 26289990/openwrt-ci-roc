<div align="center">
<h1>OpenWrt — 云编译</h1>

## 特别提示

- **本人不对任何人因使用本固件所遭受的任何理论或实际的损失承担责任！**

- **本固件禁止用于任何商业用途，请务必严格遵守国家互联网使用相关法律规定！**

## 项目说明
- 默认管理地址：**`192.168.68.1`**，主机名：**`iStoreOS`**，默认用户：**`root`**，默认密码：**`none`**
- 默认主题：**`luci-theme-footstrap`**；`/etc/rc.local` 已加入 apk 放行与定时清理缓存任务
- 内核分区：qualcommax 系列原本 6M 的 `0:HLOS` 已按 **12M** 构建，为 daed/DAE 的 eBPF + BTF 内核留出空间
- 已移除：passwall、acme、frp、vlmcsd、cpufreq；已新增：openclash、smartdns、vsftpd、cifs-mount、dufs、istore 应用商店、USB 网卡驱动及 DAE 所需内核配置
- [云编译来源](https://github.com/haiibo/OpenWrt) [视频教程](https://www.youtube.com/watch?v=6j4ofS0GT38) [问题合集](https://github.com/LiBwrt/openwrt-6.x/issues)

> **注意**：12M 内核分区需要设备端 U-Boot / GPT 分区表也已调整为 12M `0:HLOS`，否则刷入后可能无法启动。固件镜像本身只负责把内核填充到 12M；分区表请用对应机型的 12M HLOS GPT/U-Boot 事先刷入。

## 仓库说明
- 本人 fork 的仓库：[ImmortalWrt](https://github.com/laipeng668/immortalwrt) [LibWrt](https://github.com/laipeng668/openwrt-6.x)，内容大体一致。
- `ImmortalWrt` 和 `LibWrt` 分别通过 rebase 和 merge 进行更新，相互印证。
- `LibWrt` 因为 DTS 更为丰富，所以支持更多的机型。

## 定制固件
- 首先要登录 Github 账号，然后 fork 此项目到你自己的 Github 仓库。
- 修改 `configs` 目录对应的文件添加或删除插件，或者上传自己的 `xx.config` 配置文件。
- 不需要的软件包请把 `y` 改成 `n` ，仅在前面添加 `#` 是无效的。
- 插件对应名称及功能请参考恩山网友帖子：[OpenWrt软件包全量解释](https://www.right.com.cn/FORUM/forum.php?mod=viewthread&tid=8384897)。
- 如需修改默认 IP、添加或删除插件包以及一些其他设置请在 `scripts/Roc-script.sh` 文件内修改。
- 固件构建只会拉取设备配置和 `configs/General.config` 中实际启用的第三方软件包，并始终使用对应分支的最新提交。
- istore 应用商店的 `luci-app-store`、`luci-lib-taskd`、`luci-lib-xterm`、`taskd` 通过 `scripts/Roc-script.sh` 中的 `UPDATE_PACKAGE` 从 `kenzok8/small-package` 的 `main` 分支移植；`luci-theme-footstrap` 优先使用 luci feed 内置版本，缺失时回退到 `VizzleTF/luci-theme-footstrap`。
- `/etc/rc.local`、默认主题、默认 IP 与主机名由仓库 `files/` 目录覆盖写入固件；如需调整请修改 `files/etc/` 下的对应文件。
- 部分内核/软件包符号（如 `libubus20260925`、`libubox20260721`、`v2ray-geoip`、`v2ray-geosite`）依赖上游 feed 的实际版本；若 `make defconfig` 提示未知符号，请按当前 feed 中的真实包名调整 `configs/General.config`。
- 每次固件构建都会记录第三方仓库的实际分支和 commit，并在 Release 中附带 `<固件前缀>.third-party-sources.txt` 供核对；该记录文件不会写入固件。
- 添加或修改 `xx.yml` 文件，最后点击 `Actions` 运行要编译的 `workflow` 即可开始编译。
- 编译大概需要 1-2 小时，编译完成后在仓库主页 [Releases](https://github.com/laipeng668/openwrt-ci-roc/releases) 对应 Tag 标签内下载固件。

## 单独编译软件包
- 点击 `Actions` 运行 `Build-Packages`，`sdk_version` 可选择 `ALL` 同时编译全部版本，或选择 `main` 主线 snapshots、`23.05`、`24.10`、`25.12` 系列的最新稳定版 SDK。
- 默认同时编译 `x86-64` 和 `aarch64` 两个架构：`x86/64` 使用 `configs/x86-64.config + configs/Packages.config`；`aarch64` 在 `main`、`25.12` 使用 `configs/JDCloud.config + configs/Packages.config`，在 `23.05`、`24.10` 使用 SDK 脚本内置的 rax3000m 配置 + `configs/Packages.config`。
- `package` 默认是 `ALL`，下拉只保留独立软件包 `nginx`，以及 `luci-app-aria2`、`luci-app-frpc`、`luci-app-frps`、`luci-app-gecoosac`、`luci-app-lucky`、`luci-app-openlist2`、`luci-theme-argon`、`luci-theme-aurora` 这些 LuCI 入口；选择 LuCI 软件包时会同时编译并发布对应基础包或主题配置插件，其中 `luci-app-aria2` 会一并处理 `aria2` 和 `ariang`。旧的 `aria2`、`ariang`、`frp`、`gecoosac`、`lucky`、`openlist2` 输入仅作为兼容别名保留。
- 脚本会按每个矩阵的版本和架构从 `https://downloads.openwrt.org/` 自动查找对应 SDK，先验证官方签名和 SHA-256，再在本次构建中使用同一组精确 URL 与哈希，避免 snapshots 更新造成前后不一致。
- SDK 签名信任锚来自 OpenWrt 官方 [`openwrt/keyring`](https://github.com/openwrt/keyring) 密钥仓库的构建公钥，仓库内固定主指纹为 `8A8BC12F46B836C0F9CDB36F1D53D1877742E911`；未知签名会直接终止构建，官方换钥时需人工核对后更新公钥。
- `Build-Packages` 不使用 GitHub Actions 持久缓存；SDK 每次构建都会重新下载并验证签名和 SHA-256，软件包源码也会重新拉取。
- 实际编译的软件包会参考 `configs/Packages.config` 里的软件包选项，例如 `aria2`、`ariang`、`frpc`、`frps`、`nginx-full`、`lucky`、`luci-app-gecoosac`、`luci-app-argon-config`、`luci-app-aurora-config`、`luci-app-lucky`、`luci-app-openlist2`、`luci-theme-argon` 和 `luci-theme-aurora`。
- 编译的软件包来源及跟踪分支如下；每次构建都会拉取对应分支的最新提交，并把实际 commit 写入 `BUILDINFO.json`，不会固定第三方源码版本：
  - `https://github.com/laipeng668/packages` 的 `aria2` 分支：`net/aria2`
  - `https://github.com/laipeng668/packages` 的 `ariang` 分支：`net/ariang`
  - `https://github.com/laipeng668/packages` 的 `frp-binary` 分支：`net/frp`
  - `https://github.com/laipeng668/packages` 的 `nginx` 分支：`net/nginx`
  - `https://github.com/laipeng668/luci` 的 `frp` 分支：`applications/luci-app-frpc`、`applications/luci-app-frps`
  - `https://github.com/laipeng668/luci-app-gecoosac` 的 `main` 分支：`gecoosac`、`luci-app-gecoosac`
  - `https://github.com/gdy666/luci-app-lucky` 的 `main` 分支：`lucky`、`luci-app-lucky`
  - `https://github.com/laipeng668/luci-app-openlist2` 的 `main` 分支：`openlist2`、`luci-app-openlist2`
  - `https://github.com/jerrykuku/luci-theme-argon` 的 `master` 分支：`luci-theme-argon`
  - `https://github.com/jerrykuku/luci-app-argon-config` 的 `master` 分支：`luci-app-argon-config`
  - `https://github.com/eamonxg/luci-theme-aurora` 的 `master` 分支：`luci-theme-aurora`
  - `https://github.com/eamonxg/luci-app-aurora-config` 的 `master` 分支：`luci-app-aurora-config`
- 编译产物会按 `<SDK>-<软件包>-<架构>.zip` 分组打包，上传到本次 workflow 的 `Artifacts`，并发布到 `Packages` 这个 [Releases](https://github.com/laipeng668/openwrt-ci-roc/releases/tag/Packages)；普通分组内的 `.apk/.ipk` 文件也使用对应架构后缀。`luci-theme-argon` 和 `luci-theme-aurora` 是通用主题包，使用 `all` 架构后缀，`arch=ALL` 时各自只保留一份。下载后先解压，`apk` 使用 `apk add --allow-untrusted *.apk` 安装，`ipk` 使用 `opkg install *.ipk` 安装。
- 编译矩阵中部分任务失败时，工作流仍会把其他成功任务的产物发布到 `Packages` Release；如果没有任何成功产物，则跳过 Release 上传。用户主动取消工作流时不会继续发布。
- 单个矩阵内的软件包会独立记录编译结果；部分软件包失败时，已成功的软件包仍会打包上传，同时该矩阵任务保持失败状态。每个 ZIP 内包含 `BUILDINFO.json` 和 `SHA256SUMS`，用于核对 SDK、源码版本、编译结果和文件哈希。

## 页面预览
![Homepage](Homepage.png)
</div>
工作流	作用
Build-OpenWrt	底层通用编译引擎（只被 workflow_call 调用，不能手动直接运行）。负责克隆源码、屏蔽大陆镜像、更新 feeds、执行 Roc-script.sh、下载源码包、编译、整理固件、上传 Release、清理旧缓存和旧 workflow。
Build-Packages	不编译固件，只编译独立软件包（.apk/.ipk）。可选 SDK 版本 ALL/main/25.12/24.10/23.05、架构 x86-64/aarch64、包 nginx / aria2 / frp / gecoosac / lucky / openlist2 / argon / aurora 等，产物发布到 Packages Release。
IPQ60XX-LibWrt	编译高通 IPQ60xx（IPQ6018/6000）系列固件，源码 laipeng668/openwrt-6.x 的 25.12-nss 分支，6.12 内核 + 全功能 NSS。覆盖 AX1800、AX5、GL-AX1800、京东云亚瑟/雅典娜/太乙、兆能 M2 等多款机型。
IPQ807X-LibWrt	编译高通 IPQ807x 系列固件，同一源码和内核，配置 configs/IPQ807X.config。覆盖小米 AX3600/AX9000/AX6、Redmi AX6、Linksys、Netgear、Zyxel 等机型。
JDCloud-ImmortalWrt	编译京东云机型（re-ss-01 亚瑟、re-cs-02 雅典娜），源码 laipeng668/immortalwrt 的 openwrt-25.12，6.18 内核 + NSS，带 aria2、openlist2 等。
JDCloud-NoWiFi-ImmortalWrt	同上但用 JDCloud.NoWiFi.config，额外加入 re-cs-07 太乙，并移除 ath11k 无线驱动和固件，适合纯有线使用。
x86-64-ImmortalWrt	编译 x86/64 通用固件，源码官方 immortalwrt/immortalwrt 的 openwrt-25.12。除固件外还生成 ISO、QCOW2、VDI、VMDK、VHDX 虚拟机/安装镜像，带 dockerman 等插件。
Trigger-All-Workflows	手动总控：勾选以上 6 个任务后一键全部触发（原本还带每周定时，现已移除）。
简单说：前 6 个里除 Build-OpenWrt（引擎）和 Build-Packages（软件包）外，其余 5 个都是具体平台的固件编译入口；Trigger-All-Workflows 是批量手动启动器。

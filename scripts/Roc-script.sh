#!/usr/bin/env bash
set -Eeuo pipefail

WORKSPACE="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
DEVICE_CONFIG_FILE="${1:-${CONFIG_FILE:-}}"
GENERAL_CONFIG_FILE="${2:-${GENERAL_CONFIG_FILE:-configs/General.config}}"
GIT_CLONE_RETRY_COUNT="${GIT_CLONE_RETRY_COUNT:-3}"
THIRD_PARTY_SOURCES_FILE="${THIRD_PARTY_SOURCES_FILE:-$PWD/third-party-sources.txt}"

case "$GIT_CLONE_RETRY_COUNT" in
  '' | *[!0-9]* | 0)
    echo "Error: GIT_CLONE_RETRY_COUNT must be a positive integer" >&2
    exit 1
    ;;
esac

resolve_config_file() {
  local config_file="$1"

  if [ -f "$config_file" ]; then
    printf '%s\n' "$config_file"
  elif [ -f "$WORKSPACE/$config_file" ]; then
    printf '%s\n' "$WORKSPACE/$config_file"
  else
    echo "Error: configuration file was not found: $config_file" >&2
    return 1
  fi
}

CONFIG_FILES=()
if [ -n "$DEVICE_CONFIG_FILE" ]; then
  CONFIG_FILES+=("$(resolve_config_file "$DEVICE_CONFIG_FILE")")
elif [ -f .config ]; then
  # Keep direct invocations compatible with an existing OpenWrt .config.
  CONFIG_FILES+=("$PWD/.config")
else
  echo "Error: pass the device config as the first argument or CONFIG_FILE" >&2
  exit 1
fi
CONFIG_FILES+=("$(resolve_config_file "$GENERAL_CONFIG_FILE")")

config_symbol_enabled() {
  local symbol="$1"

  awk -v symbol="$symbol" '
    { sub(/\r$/, "") }
    $0 == symbol "=y" || $0 == symbol "=m" { enabled = 1; next }
    $0 == symbol "=n" || $0 == "# " symbol " is not set" { enabled = 0 }
    END { exit(enabled ? 0 : 1) }
  ' "${CONFIG_FILES[@]}"
}

target_device_package_enabled() {
  local package_name="$1"

  awk -v package_name="$package_name" '
    { sub(/\r$/, "") }
    /^CONFIG_TARGET_DEVICE_PACKAGES_[^=]+="/ {
      packages = $0
      sub(/^[^"]*"/, "", packages)
      sub(/"$/, "", packages)
      count = split(packages, values, /[[:space:]]+/)
      for (i = 1; i <= count; i++) {
        if (values[i] == package_name) {
          found = 1
        }
      }
    }
    END { exit(found ? 0 : 1) }
  ' "${CONFIG_FILES[@]}"
}

package_enabled() {
  local package_name

  for package_name in "$@"; do
    if config_symbol_enabled "CONFIG_PACKAGE_$package_name" || target_device_package_enabled "$package_name"; then
      return 0
    fi
  done

  return 1
}

# 从第三方仓库移植单个软件包，例如：
# UPDATE_PACKAGE "luci-app-store" "kenzok8/small-package" "main" "pkg"
declare -A UPDATE_PACKAGE_CACHE=()
UPDATE_PACKAGE() {
  local pkg_name="$1"
  local pkg_repo="$2"
  local pkg_branch="$3"
  local pkg_subdir="$4"
  local cache_key="${pkg_repo}:${pkg_branch}"
  local clone_dir
  local source_dir
  local target_dir
  local repo_url="https://github.com/${pkg_repo}.git"

  if [ -z "$pkg_name" ] || [ -z "$pkg_repo" ] || [ -z "$pkg_branch" ]; then
    echo "Error: UPDATE_PACKAGE requires name, repo and branch" >&2
    return 1
  fi

  if [ -n "${UPDATE_PACKAGE_CACHE[$cache_key]:-}" ] && [ -d "${UPDATE_PACKAGE_CACHE[$cache_key]}" ]; then
    clone_dir="${UPDATE_PACKAGE_CACHE[$cache_key]}"
  else
    clone_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/update-package-${pkg_name}.XXXXXX")"
    clone_with_retry "$clone_dir" \
      --depth=1 \
      --no-tags \
      --branch "$pkg_branch" \
      --single-branch \
      "$repo_url"
    UPDATE_PACKAGE_CACHE[$cache_key]="$clone_dir"
  fi
  record_git_revision "$repo_url" "$pkg_branch" "$clone_dir"

  if [ -n "$pkg_subdir" ] && [ -f "$clone_dir/$pkg_subdir/$pkg_name/Makefile" ]; then
    source_dir="$clone_dir/$pkg_subdir/$pkg_name"
  elif [ -f "$clone_dir/$pkg_name/Makefile" ]; then
    source_dir="$clone_dir/$pkg_name"
  else
    source_dir="$(find "$clone_dir" -type f -path "*/$pkg_name/Makefile" -print -quit 2>/dev/null | xargs -r dirname)"
  fi
  if [ -z "$source_dir" ] || [ ! -f "$source_dir/Makefile" ]; then
    echo "Error: Makefile not found for $pkg_name in $repo_url ($pkg_branch)" >&2
    return 1
  fi

  case "$pkg_name" in
    luci-app-* | luci-mod-* | luci-proto-*)
      target_dir="feeds/luci/applications/$pkg_name"
      ;;
    luci-lib-*)
      target_dir="feeds/luci/libs/$pkg_name"
      ;;
    luci-theme-*)
      target_dir="feeds/luci/themes/$pkg_name"
      ;;
    taskd)
      target_dir="feeds/packages/utils/taskd"
      ;;
    *)
      target_dir="feeds/packages/net/$pkg_name"
      ;;
  esac

  rm -rf "$target_dir" "package/$pkg_name"
  mkdir -p "$(dirname "$target_dir")"
  cp -a "$source_dir" "$target_dir"
  echo "Updated $pkg_name -> $target_dir"
}

clone_with_retry() {
  local target_dir="$1"
  local attempt
  shift

  for ((attempt = 1; attempt <= GIT_CLONE_RETRY_COUNT; attempt++)); do
    rm -rf "$target_dir"
    if git clone "$@" "$target_dir"; then
      return 0
    fi

    if [ "$attempt" -lt "$GIT_CLONE_RETRY_COUNT" ]; then
      echo "Git clone failed; retrying ($((attempt + 1))/$GIT_CLONE_RETRY_COUNT): ${*: -1}" >&2
      sleep $((attempt * 2))
    fi
  done

  echo "Error: git clone failed after $GIT_CLONE_RETRY_COUNT attempts: ${*: -1}" >&2
  return 1
}

record_git_revision() {
  local repo_url="$1"
  local branch="$2"
  local checkout_dir="$3"
  local commit
  local revision

  commit="$(git -C "$checkout_dir" rev-parse HEAD)"
  printf -v revision '%s\t%s\t%s' "$repo_url" "$branch" "$commit"
  grep -Fqx -- "$revision" "$THIRD_PARTY_SOURCES_FILE" || printf '%s\n' "$revision" >> "$THIRD_PARTY_SOURCES_FILE"
}

clone_repository() {
  local repo_url="$1"
  local branch="$2"
  local target_dir="$3"

  clone_with_retry "$target_dir" \
    --depth=1 \
    --no-tags \
    --branch "$branch" \
    --single-branch \
    "$repo_url"
  record_git_revision "$repo_url" "$branch" "$target_dir"
}

mkdir -p "$(dirname "$THIRD_PARTY_SOURCES_FILE")"
printf 'Repository\tBranch\tCommit\n' > "$THIRD_PARTY_SOURCES_FILE"

# 修改默认IP & 主机名 & 编译署名和时间
sed -i -e 's/192\.168\.1\.1/192.168.68.1/g' -e 's/192\.168\.2\.1/192.168.68.1/g' package/base-files/files/bin/config_generate
sed -i "s/hostname='.*'/hostname='iStoreOS'/g" package/base-files/files/bin/config_generate

# 将 qualcommax 的 6M 内核分区（0:HLOS）扩大到 12M，为 daed/DAE 的 eBPF+BTF 内核留出空间
# 注意 6M 有两种写法：6144k（普通机型）与 6272k（Netgear sxk80/sxr80/sxs80，
# 因 128k 块对齐取 49*128k=6272k）。两者都要改，否则 eBPF 内核镜像超过 6M 时
# netgear_sxr80 会在镜像打包阶段报 "Image file ... is too big"。
# 只匹配小于 12M 的这两个值：8192k/16384k 及以上机型分区本来就不止 6M，保持原样。
for image_mk in target/linux/qualcommax/image/ipq60xx.mk target/linux/qualcommax/image/ipq807x.mk; do
  [ -f "$image_mk" ] || continue
  sed -i -E 's/^([[:space:]]*KERNEL_SIZE[[:space:]]*:=[[:space:]]*)(6144k|6272k)/\112288k/' "$image_mk"
done

# 修复 6.18 内核 syncconfig 失败：Linux 6.18 新增 ARM64_BRBE（default y，依赖 ARM_PMUV3），
# 但 OpenWrt 的 config-6.18 未预置该符号，内核构建时 syncconfig 会当成 NEW 选项弹出交互询问，
# 非交互 make 下直接失败（scripts/kconfig/Makefile:85 syncconfig Error 1）。
# 该选项是 perf 分支采样功能，路由器固件用不到，显式设为 n 阻止交互。
# 直接写入 kconfig.pl 合并的输入文件 config-6.18，确保生效（幂等）。
for kernel_config in target/linux/generic/config-6.18; do
  [ -f "$kernel_config" ] || continue
  if ! grep -qE '^#?[[:space:]]*CONFIG_ARM64_BRBE' "$kernel_config"; then
    echo '# CONFIG_ARM64_BRBE is not set' >> "$kernel_config"
    echo "Added '# CONFIG_ARM64_BRBE is not set' to $kernel_config"
  fi
done

# 覆盖固件 etc 目录：rc.local、默认主题、默认 IP 与主机名
if [ -d "$WORKSPACE/files" ]; then
  mkdir -p files
  cp -a "$WORKSPACE/files/." files/
fi

luci_system_js="feeds/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/10_system.js"
firmware_version_anchor="_('Firmware Version'), (L.isObject(boardinfo.release) ? boardinfo.release.description + ' / ' : '') + (luciversion || ''),"
grep -Fq "$firmware_version_anchor" "$luci_system_js" || { echo "Error: LuCI firmware version anchor was not found in $luci_system_js" >&2; exit 1; }
sed -i "s#_('Firmware Version'), (L\.isObject(boardinfo\.release) ? boardinfo\.release\.description + ' / ' : '') + (luciversion || ''),# \
            _('Firmware Version'),\n \
            E('span', {}, [\n \
                (L.isObject(boardinfo.release)\n \
                ? boardinfo.release.description + ' / '\n \
                : '') + (luciversion || '') + ' / ',\n \
            E('a', {\n \
                href: 'https://github.com/laipeng668/openwrt-ci-roc/releases',\n \
                target: '_blank',\n \
                rel: 'noopener noreferrer'\n \
                }, [ 'Built by Roc $(date "+%Y-%m-%d %H:%M:%S")' ])\n \
            ]),#" "$luci_system_js"

# 调整NSS驱动q6_region内存区域预留大小（ipq6018.dtsi默认预留85MB，ipq6018-512m.dtsi默认预留55MB，带WiFi必须至少预留54MB，以下分别是改成预留16MB、32MB、64MB和96MB）
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x01000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x02000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x04000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi
# sed -i 's/reg = <0x0 0x4ab00000 0x0 0x[0-9a-f]\+>/reg = <0x0 0x4ab00000 0x0 0x06000000>/' target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-512m.dtsi

# 调节IPQ60XX的1.5GHz频率电压(从0.9375V提高到0.95V，过低可能导致不稳定，过高可能增加功耗和发热，具体数值需要根据实际情况调整)
# sed -i 's/opp-microvolt = <937500>;/opp-microvolt = <950000>;/' target/linux/qualcommax/patches-6.12/0038-v6.16-arm64-dts-qcom-ipq6018-add-1.5GHz-CPU-Frequency.patch

# Git稀疏克隆，只克隆指定目录到本地
git_sparse_clone() {
  local branch="$1"
  local repourl="$2"
  local repodir
  local sparse_path
  shift 2

  repodir="$(basename "${repourl%.git}")"
  clone_with_retry "$repodir" \
    --depth=1 \
    --no-tags \
    --branch "$branch" \
    --single-branch \
    --filter=blob:none \
    --sparse \
    "$repourl"
  (
    cd "$repodir"
    git sparse-checkout set "$@"
  )
  record_git_revision "$repourl" "$branch" "$repodir"

  for sparse_path in "$@"; do
    rm -rf "package/$(basename "$sparse_path")"
    mv "$repodir/$sparse_path" package/
  done
  rm -rf "$repodir"
}

# Aria2 & nginx & Go & DDNS & frp & UPnP & Wol
rm -rf feeds/packages/lang/golang
git_sparse_clone master https://github.com/laipeng668/packages lang/golang
mv package/golang feeds/packages/lang/golang

if package_enabled luci-app-aria2 aria2; then
  rm -rf feeds/packages/net/aria2
  git_sparse_clone aria2 https://github.com/laipeng668/packages net/aria2
  mv package/aria2 feeds/packages/net/aria2
fi
if package_enabled ariang; then
  rm -rf feeds/packages/net/ariang
  git_sparse_clone ariang https://github.com/laipeng668/packages net/ariang
  mv package/ariang feeds/packages/net/ariang
fi

if package_enabled nginx nginx-full nginx-ssl luci-app-nginx; then
  rm -rf feeds/packages/net/nginx
  git_sparse_clone nginx https://github.com/laipeng668/packages net/nginx
  mv package/nginx feeds/packages/net/nginx
fi

if package_enabled luci-app-ddns ddns-scripts ddns-scripts-cloudflare; then
  rm -rf feeds/packages/net/ddns-scripts
  git_sparse_clone master https://github.com/laipeng668/packages net/ddns-scripts
  mv package/ddns-scripts feeds/packages/net/ddns-scripts
fi
if package_enabled luci-app-ddns; then
  rm -rf feeds/luci/applications/luci-app-ddns
  git_sparse_clone master https://github.com/laipeng668/luci applications/luci-app-ddns
  mv package/luci-app-ddns feeds/luci/applications/luci-app-ddns
fi

if package_enabled frp frpc frps luci-app-frpc luci-app-frps; then
  rm -rf \
    feeds/packages/net/frp
  git_sparse_clone frp-binary https://github.com/laipeng668/packages net/frp
  mv package/frp feeds/packages/net/frp
fi

frp_luci_paths=()
if package_enabled luci-app-frpc; then
  rm -rf feeds/luci/applications/luci-app-frpc
  frp_luci_paths+=(applications/luci-app-frpc)
fi
if package_enabled luci-app-frps; then
  rm -rf feeds/luci/applications/luci-app-frps
  frp_luci_paths+=(applications/luci-app-frps)
fi
if [ "${#frp_luci_paths[@]}" -gt 0 ]; then
  git_sparse_clone frp https://github.com/laipeng668/luci "${frp_luci_paths[@]}"
  for frp_luci_path in "${frp_luci_paths[@]}"; do
    mv "package/$(basename "$frp_luci_path")" "feeds/luci/$frp_luci_path"
    sed -i '/^LUCI_EXTRA_DEPENDS:=/d' "feeds/luci/$frp_luci_path/Makefile"
  done
fi

if package_enabled luci-app-upnp miniupnpd; then
  rm -rf feeds/packages/net/miniupnpd
  git_sparse_clone master https://github.com/immortalwrt/packages net/miniupnpd
  mv package/miniupnpd feeds/packages/net/miniupnpd
fi
if package_enabled luci-app-upnp; then
  rm -rf feeds/luci/applications/luci-app-upnp
  git_sparse_clone master https://github.com/immortalwrt/luci applications/luci-app-upnp
  mv package/luci-app-upnp feeds/luci/applications/luci-app-upnp
fi

if package_enabled luci-app-wol; then
  rm -rf feeds/luci/applications/luci-app-wol
  git_sparse_clone master https://github.com/immortalwrt/luci applications/luci-app-wol
  mv package/luci-app-wol feeds/luci/applications/luci-app-wol
fi

# Themes and standalone applications. A config application pulls in its theme as a dependency.
if package_enabled luci-theme-argon luci-app-argon-config; then
  rm -rf feeds/luci/themes/luci-theme-argon
  clone_repository https://github.com/jerrykuku/luci-theme-argon master feeds/luci/themes/luci-theme-argon
fi
if package_enabled luci-app-argon-config; then
  rm -rf feeds/luci/applications/luci-app-argon-config
  clone_repository https://github.com/jerrykuku/luci-app-argon-config master feeds/luci/applications/luci-app-argon-config
fi

if package_enabled luci-theme-aurora luci-app-aurora-config; then
  rm -rf feeds/luci/themes/luci-theme-aurora
  clone_repository https://github.com/eamonxg/luci-theme-aurora master feeds/luci/themes/luci-theme-aurora
fi
if package_enabled luci-app-aurora-config; then
  rm -rf feeds/luci/applications/luci-app-aurora-config
  clone_repository https://github.com/eamonxg/luci-app-aurora-config master feeds/luci/applications/luci-app-aurora-config
fi

if package_enabled luci-app-openlist2 openlist2; then
  clone_repository https://github.com/laipeng668/luci-app-openlist2 main package/openlist2
fi

if package_enabled luci-app-lucky lucky; then
  clone_repository https://github.com/gdy666/luci-app-lucky main package/luci-app-lucky
fi

if package_enabled luci-app-wechatpush; then
  rm -rf feeds/luci/applications/luci-app-wechatpush
  clone_repository https://github.com/tty228/luci-app-wechatpush master package/luci-app-wechatpush
fi

if package_enabled luci-app-oaf open-app-filter; then
  rm -rf feeds/luci/applications/luci-app-appfilter feeds/packages/net/open-app-filter
  clone_repository https://github.com/destan19/OpenAppFilter.git master package/OpenAppFilter
fi

if package_enabled luci-app-gecoosac gecoosac; then
  clone_repository https://github.com/laipeng668/luci-app-gecoosac main package/luci-app-gecoosac
fi

if package_enabled luci-app-athena-led luci-i18n-athena-led-zh-cn; then
  clone_repository https://github.com/NONGFAH/luci-app-athena-led main package/luci-app-athena-led
  chmod +x package/luci-app-athena-led/root/etc/init.d/athena_led package/luci-app-athena-led/root/usr/sbin/athena-led
fi

### PassWall & OpenClash ###

if package_enabled luci-app-passwall luci-app-passwall2; then
  # 移除 OpenWrt Feeds 自带的核心库
  rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall-packages main package/passwall-packages
fi

if package_enabled luci-app-passwall; then
  rm -rf feeds/luci/applications/luci-app-passwall
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall main package/luci-app-passwall
fi

if package_enabled luci-app-passwall2; then
  rm -rf feeds/luci/applications/luci-app-passwall2
  clone_repository https://github.com/Openwrt-Passwall/openwrt-passwall2 main package/luci-app-passwall2
fi

if package_enabled luci-app-openclash; then
  rm -rf feeds/luci/applications/luci-app-openclash
  clone_repository https://github.com/vernesong/OpenClash master package/luci-app-openclash
fi

# 清理 PassWall 的 chnlist 规则文件
# echo "baidu.com"  > package/luci-app-passwall/luci-app-passwall/root/usr/share/passwall/rules/chnlist

### 应用商店(kenzok8/small-package) ###
UPDATE_PACKAGE "luci-app-store" "kenzok8/small-package" "main" "pkg"
UPDATE_PACKAGE "luci-lib-taskd" "kenzok8/small-package" "main" "pkg"
UPDATE_PACKAGE "luci-lib-xterm" "kenzok8/small-package" "main" "pkg"
UPDATE_PACKAGE "taskd" "kenzok8/small-package" "main" "pkg"

# footstrap 主题优先使用 luci feed 内置版本，缺失时回退到上游仓库
if [ ! -f feeds/luci/themes/luci-theme-footstrap/Makefile ]; then
  clone_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/footstrap.XXXXXX")"
  clone_with_retry "$clone_dir" --depth=1 --no-tags --branch main --single-branch \
    https://github.com/VizzleTF/luci-theme-footstrap.git
  record_git_revision https://github.com/VizzleTF/luci-theme-footstrap.git main "$clone_dir"
  mkdir -p feeds/luci/themes/luci-theme-footstrap
  if [ -f "$clone_dir/luci-theme-footstrap/Makefile" ]; then
    cp -a "$clone_dir/luci-theme-footstrap/." feeds/luci/themes/luci-theme-footstrap/
  else
    cp -a "$clone_dir/." feeds/luci/themes/luci-theme-footstrap/
  fi
  rm -rf "$clone_dir"
fi

./scripts/feeds update -i -a
./scripts/feeds install -a

# 修复 rust/host 编译失败：上游 25.12 的 rust 1.96.0 强制下载 CI 预编译 LLVM
# （--set=llvm.download-ci-llvm=true），该历史构件已从 ci-artifacts.rust-lang.org 删除（404），
# 导致依赖 rust/host 的 dufs（luci-app-dufs）编译中断。改为源码编译 LLVM，避开失效链接。
# 参考官方 openwrt/packages 的做法：llvm.download-ci-llvm=false
rust_makefile="feeds/packages/lang/rust/Makefile"
if [ -f "$rust_makefile" ]; then
  if grep -q 'llvm.download-ci-llvm=true' "$rust_makefile"; then
    sed -i 's/--set=llvm\.download-ci-llvm=true/--set=llvm.download-ci-llvm=false/' "$rust_makefile"
    echo "Patched rust: llvm.download-ci-llvm=true -> false (use source-built LLVM)"
  else
    echo "rust Makefile: no llvm.download-ci-llvm=true found, skip patch"
  fi
else
  echo "Warning: rust Makefile not found at $rust_makefile, skip patch" >&2
fi

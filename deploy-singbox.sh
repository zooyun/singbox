#!/bin/sh
# Deploy one VLESS+Reality inbound and one SOCKS5 landing from zooyun/singbox.
set -eu
umask 077

repo=zooyun/singbox
release=0cdf9f37ebfb30beae2cd65a6389070136ebcf12
manager=/usr/local/bin/sing-box
config_dir=/etc/sing-box
deployed_port=$config_dir/.zooyun-deploy-port

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

[ "$(id -u)" -eq 0 ] || fail '请通过 SSH 登录 VPS A 后以 root 运行。'
[ "$#" -le 1 ] || fail '用法：sh deploy-singbox.sh [Reality TCP 端口]'
[ -t 0 ] || fail '请从交互式终端运行，以便输入 B 的地址和认证信息。'
case $(uname -m) in
    x86_64 | amd64 | aarch64 | arm64) ;;
    *) fail '请在 64 位 x86 或 ARM Linux VPS 上运行。' ;;
esac

port=${1:-443}
fresh=1
if [ -f "$deployed_port" ]; then
    IFS= read -r port < "$deployed_port" || fail '无法读取本脚本已创建的入站端口。'
    [ "$#" -eq 0 ] || [ "$1" = "$port" ] ||
        fail "本脚本已部署端口 $port，重试请使用原端口。"
    fresh=0
elif [ -e "$config_dir" ] || [ -e "$manager" ] || [ -L "$manager" ] ||
    command -v sing-box >/dev/null 2>&1; then
    fail '检测到已有 sing-box 安装或配置，请使用原地升级流程。'
fi

case $port in
    '' | 0* | *[!0-9]*) fail 'Reality 端口须为 1 至 65535 的整数。' ;;
esac
[ "${#port}" -le 5 ] && [ "$port" -le 65535 ] ||
    fail 'Reality 端口须为 1 至 65535 的整数。'

missing=
for cmd in bash wget curl jq ip ss flock getent tar; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        missing="$missing $cmd"
    fi
done
if [ -n "$missing" ]; then
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
            bash ca-certificates curl iproute2 jq libc-bin tar util-linux wget
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache bash ca-certificates curl flock iproute2 jq musl-utils tar wget
    else
        fail "缺少系统工具：$missing。请安装后重新运行。"
    fi
fi

inbound=VLESS-REALITY-$port.json
if [ "$fresh" -eq 1 ]; then
    listeners=$(ss -H -ltn "sport = :$port") || fail "无法检查 TCP $port。"
    [ -z "$listeners" ] || fail "TCP $port 已占用。请指定一个空闲端口。"
    temp_dir=$(mktemp -d)
    trap 'rm -rf -- "$temp_dir"' 0
    wget -qO "$temp_dir/upstream-install.sh" \
        "https://raw.githubusercontent.com/$repo/$release/install.sh" ||
        fail "无法从 GitHub 下载 $repo 的安装脚本。"

    # Keep the fork installer and package on the same commit, with Reality as the first inbound.
    [ "$(grep -Fxc '    add hy2' "$temp_dir/upstream-install.sh")" -eq 1 ] &&
        grep -Fq '/archive/refs/heads/main.tar.gz' "$temp_dir/upstream-install.sh" ||
        fail '安装脚本与预期版本不符。'
    sed \
        -e 's~^    add hy2$~    add reality "$initial_reality_port" || exit_and_del_tmpdir~' \
        -e "s~/archive/refs/heads/main.tar.gz~/archive/$release.tar.gz~" \
        "$temp_dir/upstream-install.sh" > "$temp_dir/install.sh"
    bash -n "$temp_dir/install.sh"
    printf '正在安装 %s，并创建 TCP %s 上的 VLESS+Reality 入站。\n' "$repo" "$port"
    initial_reality_port="$port" is_dont_show_info=1 TERM="${TERM:-dumb}" \
        bash "$temp_dir/install.sh"

    [ -x "$manager" ] && [ -f "$config_dir/conf/$inbound" ] ||
        fail '安装未生成预期的 VLESS+Reality 入站，请检查安装输出。'
    "$manager" bin check -c "$config_dir/config.json" -C "$config_dir/conf"
    printf '%s\n' "$port" > "$deployed_port"
fi

[ -x "$manager" ] && [ -f "$config_dir/conf/$inbound" ] ||
    fail '找不到本脚本创建的入站，请检查 sing-box 安装。'

printf '\n请配置 VPS B 上的 SOCKS5。用户名留空表示无需认证。\n'
"$manager" socks5 set "$inbound"
"$manager" socks5 status "$inbound"
if ! "$manager" socks5 test "$inbound"; then
    fail "B 的出口测试失败。请检查 B 的地址、端口和认证，然后重新运行本脚本。已创建的入站会复用。"
fi

printf '\n请在 VPS A 的安全组或防火墙放行 TCP %s。\n' "$port"
printf '请将下方 VLESS 链接导入客户端。\n'
"$manager" url "$inbound"
printf '\n升级内核可运行 sing-box update core，更新管理脚本可运行 sing-box update sh。\n'


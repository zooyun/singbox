#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
is_core_bin=$(command -v "${SING_BOX_BIN:-sing-box}")
is_core_dir=$(mktemp -d)
trap 'rm -rf -- "$is_core_dir"' EXIT
is_core=sing-box
is_conf_dir=$is_core_dir/conf
is_config_json=$is_core_dir/config.json
mkdir "$is_conf_dir" "$is_core_dir/bin"
err() { printf '%s\n' "$*" >&2; exit 1; }
load() { source "src/$1"; }
warn() { printf '%s\n' "$*" >&2; }

# Fake Linux host and service operations. Use the real core for all config checks.
getent() { printf '%s STREAM\n' "${MOCK_ADDRESS:-192.0.2.20}"; }
ip() { printf '%s via 192.0.2.1\n' "$3"; }
flock() { return 0; }
type() { if [[ $* == '-P systemctl' ]]; then echo systemctl; fi; }
systemctl() {
    if [[ $1 == restart && -f $is_core_dir/fail-restart ]]; then
        rm "$is_core_dir/fail-restart"
        return 1
    fi
    return 0
}
curl() {
    local body
    IFS= read -r body || true
    [[ $* == *'socks5h://landing.example:1080'* ]] || return 1
    [[ $body == 'proxy-user = "test:p//a\"ss\\word"' ]] || return 1
    printf '192.0.2.20'
}

# The real main dispatcher initializes some optional globals and uses empty positional arguments.
set +u
load core.sh
load socks5.sh
cat > "$is_config_json" <<'EOF'
{"outbounds":[{"type":"direct","tag":"direct"}]}
EOF
keypair=$("$is_core_bin" generate reality-keypair)
private_key=$(awk '/PrivateKey:/ {print $2}' <<< "$keypair")
public_key=$(awk '/PublicKey:/ {print $2}' <<< "$keypair")
first=VLESS-REALITY-28443.json
second=VLESS-REALITY-28444.json
renamed=VLESS-REALITY-28445.json

fixture() {
    jq -n --arg tag "$1" --argjson port "$2" --arg key "$private_key" --arg pub "$public_key" '{
        inbounds: [{type:"vless", tag:$tag, listen:"::", listen_port:$port,
            users:[{uuid:"7412390f-e228-4e97-9b4c-9e5cab8bb78d",flow:"xtls-rprx-vision"}],
            tls:{enabled:true, server_name:"example.org",
                reality:{enabled:true, private_key:$key, short_id:[""], handshake:{server:"example.org",server_port:443}}}}],
        outbounds:[{type:"direct"}, {type:"direct",tag:("public_key_" + $pub + "_" + $tag)}]
    }'
}
# Both menu entry points can exit without needing an inbound.
output=$(printf '11\n7\n' | main main 2>&1)
[[ $output == *"SOCKS5 落地"* && $output == *"添加或更换 B"* ]]
printf '1\n' | main socks5 > /dev/null 2>&1 && err "Expected no-inbound failure."
fixture "$first" 28443 > "$is_conf_dir/$first"
fixture "$second" 28444 > "$is_conf_dir/$second"

reject() {
    if "$@"; then err "Expected command failure: $*"; fi
}

main socks5 status "$first" | grep -q 未配置
reject main socks5 set "$first" landing.example 65536
cp "$is_conf_dir/$first" "$is_core_dir/initial"
cat > "$is_conf_dir/00-precedence.json" <<'EOF'
{"route":{"rules":[{"inbound":["VLESS-REALITY-28443.json"],"action":"route","outbound":"direct"}]}}
EOF
reject main socks5 set "$first" landing.example 1080 <<< ""
cmp "$is_core_dir/initial" "$is_conf_dir/$first"
rm "$is_conf_dir/00-precedence.json"
# Select the first Reality inbound through the main menu and provide B's credentials.
printf '11\n1\n1\nlanding.example\n01080\ntest\np//a"ss\\word\n' | main main
status=$(main socks5 status "$first")
[[ $status == *已启用* && $status == *landing.example* && $status != *test:* ]]
printf '3\n1\n' | main socks5 | grep -q '192.0.2.20'
printf '6\n3\n' | main socks5
main socks5 status "$first" | grep -q 已启用
jq -e --arg tag "$first" '.route.rules[0].inbound == [$tag] and .outbounds[-1].domain_resolver == "zooyun-socks5-local"
    and (.outbounds[-1].password == "p//a\"ss\\word")' "$is_conf_dir/$first" >/dev/null
reject main socks5 set "$second" landing.example 1080 <<< ""
MOCK_ADDRESS=127.0.0.1 reject main socks5 set "$first" 127.0.0.1 1080 <<< ""

main socks5 off "$first"
main socks5 status "$first" | grep -q 已关闭
jq -e '(.route.rules | length == 0) and (.outbounds[-1].type == "socks")' "$is_conf_dir/$first" >/dev/null
main socks5 on "$first"
cp "$is_conf_dir/$first" "$is_core_dir/active"
touch "$is_core_dir/fail-restart"
reject main socks5 off "$first"
cmp "$is_core_dir/active" "$is_conf_dir/$first"

(
    set +e
    ip=192.0.2.10
    _green() { :; }
    manage() { :; }
    main fix "$first"
) > /dev/null
jq -e --arg tag "$first" '.route.rules[0].inbound == [$tag] and .outbounds[-1].username == "test"' \
        "$is_conf_dir/$first" >/dev/null
socks5_replace_inbound "$is_conf_dir/$first" "$is_conf_dir/$renamed" "$(fixture "$renamed" 28445)"
[[ ! -e $is_conf_dir/$first ]]
jq -e --arg tag "$renamed" '.route.rules[0].inbound == [$tag] and .outbounds[-1].username == "test"' \
    "$is_conf_dir/$renamed" >/dev/null
main socks5 remove "$renamed"
main socks5 status "$renamed" | grep -q 未配置
main socks5 set "$second" 192.0.2.20 1080 <<< ""
jq -e '.outbounds[-1] | .type == "socks" and (has("username") | not) and (has("domain_resolver") | not)' \
    "$is_conf_dir/$second" >/dev/null

printf 'SOCKS5 lifecycle passed with %s\n' "$("$is_core_bin" version | sed -n '1p')"


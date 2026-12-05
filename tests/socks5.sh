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
type() {
    case $* in
        '-P systemctl') echo systemctl ;;
        '-P rc-service') ;;
        *) builtin type "$@" ;;
    esac
}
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
unbound=VLESS-REALITY-28446.json

fixture() {
    jq -n --arg tag "$1" --argjson port "$2" --arg key "$private_key" --arg pub "$public_key" '{
        inbounds: [{type:"vless", tag:$tag, listen:"::", listen_port:$port,
            users:[{uuid:"7412390f-e228-4e97-9b4c-9e5cab8bb78d",flow:"xtls-rprx-vision"}],
            tls:{enabled:true, server_name:"example.org",
                reality:{enabled:true, private_key:$key, short_id:[""], handshake:{server:"example.org",server_port:443}}}}],
        outbounds:[{type:"direct"}, {type:"direct",tag:("public_key_" + $pub + "_" + $tag)}]
    }'
}
fixture "$first" 28443 > "$is_conf_dir/$first"
fixture "$second" 28444 > "$is_conf_dir/$second"
fixture "$unbound" 28446 > "$is_conf_dir/$unbound"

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
printf 'test\np//a"ss\\word\n' | main socks5 set "$first" landing.example 01080
jq -e --arg tag "$first" '.route.rules[0].inbound == [$tag] and .outbounds[-1].domain_resolver == ("dns:zooyun-socks5:" + $tag)
    and (.outbounds[-1].password == "p//a\"ss\\word")' "$is_conf_dir/$first" >/dev/null

# Re-create the original on-disk format to simulate a script upgrade.
jq '.outbounds[-1] |= (.tag = "zooyun-socks5" | .domain_resolver = "zooyun-socks5-local")
    | .dns.servers[-1].tag = "zooyun-socks5-local"
    | del(.route.default_domain_resolver)
    | .route.rules[0].outbound = "zooyun-socks5"' "$is_conf_dir/$first" > "$is_core_dir/legacy"
cp "$is_core_dir/legacy" "$is_conf_dir/$first"
status=$(main socks5 status "$first")
[[ $status == *已启用* && $status == *landing.example* && $status != *test:* ]]
main socks5 test "$first" | grep -q '192.0.2.20'
main socks5 set "$second" other.example 1081 <<< ""
cmp "$is_core_dir/legacy" "$is_conf_dir/$first"

merged=$is_core_dir/merged.json
merge_config() {
    "$is_core_bin" check -c "$is_config_json" -C "$is_conf_dir"
    "$is_core_bin" merge "$merged" -c "$is_config_json" -C "$is_conf_dir"
}
merge_config
jq -e --arg first "$first" --arg second "$second" --arg unbound "$unbound" '
    def routes($inbound): [.route.rules[] | select(.inbound == [$inbound] or .inbound == $inbound) | .outbound];
    routes($first) == ["zooyun-socks5"]
    and routes($second) == ["zooyun-socks5:" + $second]
    and routes($unbound) == []
    and (.route.final // .outbounds[0].tag) == "direct"
    and ([.outbounds[] | select(.type == "socks") | .server] | sort) == ["landing.example", "other.example"]
    and ([.dns.servers[].tag] | unique | length) == 2
' "$merged" >/dev/null

cp "$is_conf_dir/$second" "$is_core_dir/second-original"
cat > "$is_conf_dir/00-precedence.json" <<'EOF'
{"route":{"rules":[{"inbound":["VLESS-REALITY-28443.json"],"action":"route","outbound":"direct"}]}}
EOF
# Reject changes even if the shadowed inbound is not the selected one.
reject main socks5 set "$second" landing.example 1080 <<< ""
cmp "$is_core_dir/second-original" "$is_conf_dir/$second"
cat > "$is_conf_dir/00-precedence.json" <<'EOF'
{"route":{"rules":[{"inbound":["VLESS-REALITY-28446.json"],"action":"route","outbound":"direct"}]}}
EOF
main socks5 set "$second" landing.example 1080 <<< ""
rm "$is_conf_dir/00-precedence.json"
# The same host and port can be shared, with independent authentication and tags.
merge_config
jq -e '[.outbounds[] | select(.type == "socks")] as $out
    | ($out | length) == 2 and all($out[]; .server == "landing.example" and .server_port == 1080)
      and ([$out[] | .tag] | unique | length) == 2
      and ([$out[] | .username // ""] | sort) == ["", "test"]' "$merged" >/dev/null
cp "$is_conf_dir/$second" "$is_core_dir/second-shared"
MOCK_ADDRESS=127.0.0.1 reject main socks5 set "$first" 127.0.0.1 1080 <<< ""

touch "$is_core_dir/fail-restart"
reject main socks5 off "$first"
cmp "$is_core_dir/legacy" "$is_conf_dir/$first"
# An old disabled binding can be read and enabled without re-entering credentials.
jq '.route.rules = []' "$is_core_dir/legacy" > "$is_conf_dir/$first"
main socks5 status "$first" | grep -q 已关闭
main socks5 on "$first"
jq -e --arg name "$first" '
    .outbounds[-1].tag == ("zooyun-socks5:" + $name)
    and .outbounds[-1].domain_resolver == ("dns:zooyun-socks5:" + $name)
    and .outbounds[-1].username == "test"
' "$is_conf_dir/$first" >/dev/null
cp "$is_conf_dir/$first" "$is_core_dir/active"
touch "$is_core_dir/fail-restart"
reject main socks5 off "$first"
cmp "$is_core_dir/active" "$is_conf_dir/$first"
main socks5 off "$first"
main socks5 status "$first" | grep -q 已关闭
jq -e '(.route.rules | length == 0) and (.outbounds[-1].type == "socks")' "$is_conf_dir/$first" >/dev/null
main socks5 on "$first"
cmp "$is_core_dir/second-shared" "$is_conf_dir/$second"

(
    set +e
    ip=192.0.2.10
    _green() { :; }
    manage() { :; }
    main fix "$first"
) > /dev/null
jq -e --arg tag "$first" '.route.rules[0].inbound == [$tag] and .outbounds[-1].username == "test"' \
        "$is_conf_dir/$first" >/dev/null
cp "$is_conf_dir/$first" "$is_core_dir/before-rename"
renamed_fixture=$(fixture "$renamed" 28445)
touch "$is_core_dir/fail-restart"
reject socks5_replace_inbound "$is_conf_dir/$first" "$is_conf_dir/$renamed" "$renamed_fixture"
cmp "$is_core_dir/before-rename" "$is_conf_dir/$first"
[[ ! -e $is_conf_dir/$renamed ]]
socks5_replace_inbound "$is_conf_dir/$first" "$is_conf_dir/$renamed" "$renamed_fixture"
[[ ! -e $is_conf_dir/$first ]]
jq -e --arg tag "$renamed" '.route.rules[0].inbound == [$tag]
    and .route.rules[0].outbound == ("zooyun-socks5:" + $tag) and .outbounds[-1].username == "test"' \
    "$is_conf_dir/$renamed" >/dev/null
main socks5 remove "$renamed"
main socks5 status "$renamed" | grep -q 未配置
cmp "$is_core_dir/second-shared" "$is_conf_dir/$second"
main socks5 status "$second" | grep -q 已启用
main socks5 set "$second" 192.0.2.20 1080 <<< ""
jq -e '.outbounds[-1] | .type == "socks" and (has("username") | not) and (has("domain_resolver") | not)' \
    "$is_conf_dir/$second" >/dev/null

# Select the second inbound from the real main menu and replace only its landing.
cp "$is_conf_dir/$renamed" "$is_core_dir/renamed-unbound"
cat > "$is_config_json" <<'EOF'
{"outbounds":[{"type":"direct","tag":"direct"}],"dns":{"servers":[{"type":"local","tag":"operator-dns"}]},"route":{"default_domain_resolver":{"server":"operator-dns"}}}
EOF
menu_output=$(
    set +e
    ip=192.0.2.10
    _green() { :; }
    _red() { :; }
    main main <<< $'2\n1\n6\nmenu.example\n1082\n' 2>&1
)
[[ $menu_output == *'6) 添加／修改 SOCKS5 落地'* && $menu_output == *"$second：SOCKS5 配置已应用（set）。"* ]]
main socks5 status "$second" | grep -q menu.example
cmp "$is_core_dir/renamed-unbound" "$is_conf_dir/$renamed"
merge_config
jq -e '.route.default_domain_resolver | . == "operator-dns" or .server == "operator-dns"' "$merged" >/dev/null
main socks5 remove "$second"
merge_config
jq -e '([.outbounds[] | select(.type == "socks")] | length) == 0
    and ([.dns.servers[].tag] == ["operator-dns"])
    and (.route.final // .outbounds[0].tag) == "direct"' "$merged" >/dev/null

printf 'SOCKS5 lifecycle passed with %s\n' "$("$is_core_bin" version | sed -n '1p')"


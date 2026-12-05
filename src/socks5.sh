# The binding lives alongside its inbound, including while disabled.
socks5_tag_prefix=zooyun-socks5:
socks5_legacy_tag=zooyun-socks5
socks5_legacy_resolver=zooyun-socks5-local

socks5_add_default_resolver() {
    local staging=$1 original=$2 fragment
    local -a configs=("$staging/config.json" "$original")
    for fragment in "$staging/conf/"*.json; do
        [[ ! -f $fragment ]] || configs+=("$fragment")
    done
    # More than one DNS server requires an explicit dial resolver on newer cores.
    # An existing operator-configured default takes precedence over our local servers.
    jq -cs --arg prefix "dns:$socks5_tag_prefix" '
        all(.[].route.default_domain_resolver | select(. != null and . != "");
            type == "string" and startswith($prefix))
    ' "${configs[@]}"
}

socks5_existing_tag() {
    local file=$1
    jq -r --arg tag "$socks5_tag_prefix${file##*/}" --arg legacy "$socks5_legacy_tag" '
        [.outbounds[]? | select(.tag == $tag or .tag == $legacy)]
        | if length == 0 then empty
          elif length == 1 and .[0].type == "socks" then .[0].tag
          else error("invalid managed SOCKS5 outbound") end
    ' "$file"
}

socks5_rebuild() {
    local previous=$1 old_tag=$2 old_resolver=$3 tag=$4 resolver=$5 add_default=$6
    jq -e --slurpfile previous "$previous" --arg old_tag "$old_tag" --arg tag "$tag" \
        --arg old_resolver "$old_resolver" --arg resolver "$resolver" --argjson add_default "$add_default" '
        $previous[0] as $old
        | if .inbounds[0].type != "vless" or .inbounds[0].tls.reality.enabled != true
            then error("SOCKS5 requires VLESS Reality") else . end
        | .inbounds[0].tag as $inbound
        | .outbounds += [$old.outbounds[] | select(.tag == $old_tag)
            | .tag = $tag
            | if .domain_resolver == $old_resolver then .domain_resolver = $resolver else . end]
        | if any($old.dns.servers[]?; .tag == $old_resolver) then
            .dns.servers += [$old.dns.servers[] | select(.tag == $old_resolver) | .tag = $resolver]
            | if $add_default then .route.default_domain_resolver = $resolver else . end
          else . end
        | if ($old.route.default_domain_resolver // "" | length > 0)
                and $old.route.default_domain_resolver != $old_resolver
            then .route.default_domain_resolver = $old.route.default_domain_resolver else . end
        | if any($old.route.rules[]?; .outbound == $old_tag)
            then .route.rules += [{inbound: [$inbound], action: "route", outbound: $tag}] else . end
    '
}

socks5_check_peer() {
    local server=$1 address family route addresses reachable
    command -v getent >/dev/null && command -v ip >/dev/null ||
        err "检查落地地址需要 getent 和 ip。"
    addresses=$(getent ahosts "$server" | awk '{print $1}' | sort -u)
    if [[ ! $addresses ]]; then
        addresses=$(getent hosts "$server" | awk '{print $1}' | sort -u)
    fi
    [[ $addresses ]] || err "无法解析 SOCKS5 服务器：$server"
    while IFS= read -r address; do
        case $address in
            127.* | 0.0.0.0 | :: | ::1 | ::ffff:127.*)
                err "SOCKS5 服务器必须是 VPS B，不能指向本机。"
                ;;
            *:*) family=-6 ;;
            *) family=-4 ;;
        esac
        route=$(ip "$family" route get "$address" 2>/dev/null) || continue
        case $route in
            local\ * | broadcast\ * | multicast\ *)
                err "SOCKS5 服务器必须是 VPS B，不能指向本机。"
                ;;
        esac
        reachable=1
    done <<< "$addresses"
    [[ $reachable ]] || err "VPS A 没有到 SOCKS5 服务器的路由。"
}

# Use the same filenames and layout as the real service to retain core merge order.
socks5_stage_configs() {
    local staging=$1 excluded=$2 fragment
    mkdir "$staging/conf" || return 1
    cp -- "$is_config_json" "$staging/config.json" || return 1
    for fragment in "$is_conf_dir"/*.json; do
        [[ $fragment == "$excluded" || ! -f $fragment ]] && continue
        cp -- "$fragment" "$staging/conf/" || return 1
    done
}

socks5_validate() {
    local staging=$1
    "$is_core_bin" check -c "$staging/config.json" -C "$staging/conf" >/dev/null 2>&1 ||
        { warn "配置未通过 sing-box check，请检查当前内核版本和原配置。"; return 1; }
    "$is_core_bin" merge "$staging/merged.json" -c "$staging/config.json" -C "$staging/conf" >/dev/null 2>&1 ||
        { warn "无法验证合并后的路由。"; return 1; }
    jq -es --slurpfile merged "$staging/merged.json" \
        --arg prefix "$socks5_tag_prefix" --arg legacy "$socks5_legacy_tag" '
        def managed: strings | select(. == $legacy or startswith($prefix));
        def inbound_tags: if type == "string" then [.] else . end;
        # Only skip preceding rules whose inbound match is provably disjoint.
        def excludes($inbound):
            .type != "logical" and .invert != true
            and (.inbound | inbound_tags | type == "array" and length > 0 and index($inbound) == null);
        def matches($inbound; $tag):
            (.inbound | inbound_tags) == [$inbound] and .outbound == $tag
            and (.action // "route") == "route"
            and (del(.inbound, .outbound, .action) == {});
        $merged[0] as $config
        | ($config.route.rules // []) as $rules
        | ($config.route.final // "" | if length == 0 then $config.outbounds[0].tag else . end) as $default
        | [$config.outbounds[]? | .tag | managed] as $tags
        | [ .[] as $fragment
            | $fragment.outbounds[]? | (.tag | managed) as $tag
            | {tag: $tag, inbound: $fragment.inbounds[0].tag,
               enabled: any($fragment.route.rules[]?; .outbound == $tag)} ] as $bindings
        | ($default | IN($tags[]) | not)
          and ($tags | sort) == ([$bindings[].tag] | sort)
          and ($tags | length) == ($tags | unique | length)
          and all($bindings[];
            .tag as $tag | .inbound as $inbound | .enabled as $enabled
            | [$rules[] | select(.outbound == $tag)] | length == (if $enabled then 1 else 0 end)
            and (if $enabled then
                $inbound != null
                and ([$config.inbounds[]? | select(.tag == $inbound)] | length == 1)
                and ((first($rules[] | select(excludes($inbound) | not)) // {}) | matches($inbound; $tag))
                else true end))
    ' "$staging/conf/"*.json >/dev/null 2>&1 ||
        { warn "SOCKS5 路由顺序、标签或默认出站冲突，请检查合并后的配置。"; return 1; }
}

socks5_restart_or_restore() {
    local staging=$1 old=$2 target=$3
    load systemd.sh
    if restart_core_checked; then
        return 0
    fi
    if [[ $old != "$target" ]] && ! mv -- "$target" "$staging/failed"; then
        trap - EXIT
        err "服务启动失败，原配置位于 $staging/original"
    fi
    if ! mv -f -- "$staging/original" "$old"; then
        trap - EXIT
        err "服务启动失败，原配置位于 $staging/original"
    fi
    restart_core_checked >/dev/null 2>&1 || err "已恢复配置，但原服务未能启动。"
    err "服务启动失败，已恢复原配置。"
}

# Rebuild on a private copy so the original stays on disk until the new tag passes validation.
socks5_replace_inbound() (
    umask 077
    local old=$1 target=$2 json=$3 temp candidate lock old_tag old_resolver tag add_default
    command -v flock >/dev/null || return 1
    exec {lock}>"$is_core_dir/.socks5.lock" && flock -x "$lock" || return 1
    [[ $old == "$target" || ! -e $target ]] || return 1
    old_tag=$(socks5_existing_tag "$old") && [[ $old_tag ]] || return 1
    old_resolver=dns:$old_tag
    [[ $old_tag != "$socks5_legacy_tag" ]] || old_resolver=$socks5_legacy_resolver
    tag=$socks5_tag_prefix${target##*/}
    temp=$(mktemp -d "$is_core_dir/.socks5.XXXXXXXX") || return 1
    trap 'rm -rf -- "$temp"' EXIT
    socks5_stage_configs "$temp" "$old" || return 1
    cp -- "$old" "$temp/original" || return 1
    add_default=$(socks5_add_default_resolver "$temp" "$temp/original") || return 1
    candidate=$temp/conf/${target##*/}
    socks5_rebuild "$temp/original" "$old_tag" "$old_resolver" "$tag" "dns:$tag" "$add_default" <<< "$json" > "$candidate" || return 1
    socks5_validate "$temp" || return 1
    cmp -s -- "$old" "$temp/original" || return 1
    if [[ $old != "$target" ]]; then
        mv -- "$old" "$temp/original" || return 1
        if ! mv -- "$candidate" "$target"; then
            if ! mv -- "$temp/original" "$old"; then
                trap - EXIT
                warn "原入站配置位于 $temp/original"
            fi
            return 1
        fi
    else
        mv -f -- "$candidate" "$old" || return 1
    fi
    socks5_restart_or_restore "$temp" "$old" "$target"
)

socks5_command() (
    umask 077
    set +x
    local action=$1 name=$2 server=$3 port=$4 user pass file inbound upstream enabled
    local temp candidate peer config socks5_lock tag resolver old_tag old_resolver add_default
    case $action in
        set | on | off | remove | status | test) ;;
        *) err "用法：sing-box socks5 {set|on|off|remove|status|test} 入站文件名 [服务器 端口]" ;;
    esac
    if [[ $action != set && $# -ne 2 || $action == set && $# -gt 4 ]]; then
        err "参数数量错误，请运行 sing-box help。"
    fi
    [[ $name && $name != */* && $name != .* ]] || err "请输入 sing-box info 中显示的完整入站文件名。"
    [[ $name == *.json ]] || name+=.json
    file=$is_conf_dir/$name
    if [[ $action != status && $action != test ]]; then
        command -v flock >/dev/null || err "修改 SOCKS5 配置需要 flock。"
        exec {socks5_lock}>"$is_core_dir/.socks5.lock" || return 1
        flock -x "$socks5_lock" || return 1
    fi
    [[ -f $file && ! -L $file ]] || err "找不到入站配置：$name"
    inbound=$(jq -er '.inbounds | select(length == 1) | .[0]
        | select(.type == "vless" and .tls.reality.enabled == true) | .tag | strings | select(length > 0)' "$file") ||
        err "只可绑定单个 VLESS+Reality 入站：$name"

    if [[ $action == set ]]; then
        [[ $server ]] || read -r -p "VPS B SOCKS5 地址：" server || return 1
        [[ $port ]] || read -r -p "VPS B SOCKS5 端口：" port || return 1
        server=${server#[}
        server=${server%]}
        [[ $server =~ ^[a-zA-Z0-9][a-zA-Z0-9.:-]*$ || $server =~ ^:[0-9a-fA-F:]+$ ]] ||
            err "请输入域名或 IPv4/IPv6 地址。"
        [[ $port =~ ^[0-9]{1,5}$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) ||
            err "端口必须介于 1 和 65535 之间。"
        port=$((10#$port))
        read -r -p "SOCKS5 用户名（无认证直接回车）：" user || return 1
        if [[ $user ]]; then
            read -r -s -p "SOCKS5 密码：" pass || return 1
            [[ -t 0 ]] && printf '\n' >&2
            [[ $pass && $user != *:* && ! $user =~ [[:cntrl:]] && ! $pass =~ [[:cntrl:]] ]] ||
                err "请输入有效的用户名和密码。用户名不能含冒号。"
            local LC_ALL=C
            (( ${#user} <= 255 && ${#pass} <= 255 )) || err "SOCKS5 用户名和密码最多 255 字节。"
        fi
    fi

    tag=$socks5_tag_prefix$name
    resolver=dns:$tag
    old_tag=$(socks5_existing_tag "$file") || return 1
    if [[ $old_tag ]]; then
        upstream=$(jq -c --arg tag "$old_tag" '.outbounds[] | select(.tag == $tag)' "$file") || return 1
        enabled=$(jq -r --arg tag "$old_tag" 'any(.route.rules[]?; .outbound == $tag)' "$file") || return 1
    fi
    if [[ $action != set && ! $upstream ]]; then
        [[ $action == status ]] && { printf '%s：未配置 SOCKS5 落地\n' "$name"; return; }
        err "此入站尚未配置 SOCKS5 落地。"
    fi
    case $action in
        status)
            jq -r --arg name "$name" --argjson enabled "$enabled" '
                "\($name)：\(if $enabled then "已启用" else "已关闭" end) · \(.server) · 端口 \(.server_port)"
            ' <<< "$upstream"
            return
            ;;
        test | on)
            server=$(jq -r .server <<< "$upstream") || return 1
            port=$(jq -r .server_port <<< "$upstream") || return 1
            ;;
    esac
    case $action in
        set | on | test) socks5_check_peer "$server" ;;
    esac
    if [[ $action == test ]]; then
        command -v curl >/dev/null || err "测试需要 curl。"
        "$is_core_bin" check -c "$is_config_json" -C "$is_conf_dir" >/dev/null 2>&1 ||
            err "当前配置未通过 sing-box check。"
        peer=$server
        [[ $peer == *:* ]] && peer="[$peer]"
        config=$(jq -r 'if .username then "proxy-user = " + ((.username + ":" + .password) | @json) else "" end' <<< "$upstream") ||
            return 1
        printf 'SOCKS5 出口 IP：'
        if ! curl -q --config - --noproxy "" --proxy "socks5h://$peer:$port" \
            --connect-timeout 8 --max-time 15 --fail --silent https://api.ipify.org <<< "$config"; then
            printf '\n' >&2
            err "无法通过 B 发出 HTTPS 请求。请检查 B 的监听端口、认证和出站。"
        fi
        printf '\n'
        return
    fi

    temp=$(mktemp -d "$is_core_dir/.socks5.XXXXXXXX") || return 1
    trap 'rm -rf -- "$temp"' EXIT
    socks5_stage_configs "$temp" "$file" || return 1
    cp -- "$file" "$temp/original" || return 1
    candidate=$temp/conf/$name
    add_default=$(socks5_add_default_resolver "$temp" "$temp/original") || return 1
    old_resolver=dns:$old_tag
    [[ $old_tag != "$socks5_legacy_tag" ]] || old_resolver=$socks5_legacy_resolver

    # Pass credentials on stdin. Preserve the existing outbounds and route rules.
    printf '%s\n%s' "$user" "$pass" | jq -e --rawfile source "$temp/original" \
        --arg action "$action" --arg tag "$tag" --arg resolver "$resolver" \
        --arg old_tag "$old_tag" --arg old_resolver "$old_resolver" \
        --argjson add_default "$add_default" \
        --arg inbound "$inbound" --arg server "$server" --argjson port "${port:-0}" -Rs '
        (split("\n") | {username: .[0], password: .[1]}) as $auth
        | ($source | fromjson)
        | if $old_tag != "" then
            (if $action == "set" or $action == "remove" then
                .outbounds |= map(select(.tag != $old_tag))
                | if .dns.servers then .dns.servers |= map(select(.tag != $old_resolver)) else . end
            else
                (.outbounds[] | select(.tag == $old_tag)) |=
                    (.tag = $tag | if .domain_resolver == $old_resolver then .domain_resolver = $resolver else . end)
                | (.dns.servers[]? | select(.tag == $old_resolver) | .tag) = $resolver
            end)
            | if .route.rules then .route.rules |= map(select(.outbound != $old_tag)) else . end
            | if .route.default_domain_resolver == $old_resolver
                then del(.route.default_domain_resolver) else . end
          else . end
        | if $action == "set" then
            ($server | test("^[0-9.]+$") or contains(":")) as $ip
            | .outbounds += ([{type: "socks", tag: $tag, version: "5", server: $server, server_port: $port}
                + (if $auth.username != "" then $auth else {} end)
                + (if $ip then {} else {domain_resolver: $resolver} end)])
            | if $ip then . else .dns.servers += [{tag: $resolver, type: "local"}] end
          else . end
        | if $add_default and any(.dns.servers[]?; .tag == $resolver)
            then .route.default_domain_resolver = $resolver else . end
        | if $action == "set" or $action == "on" then
            .route.rules = ([{inbound: [$inbound], action: "route", outbound: $tag}] + (.route.rules // []))
          else . end
    ' > "$candidate" || err "生成 SOCKS5 配置失败。"
    socks5_validate "$temp" || err "验证失败，已保留原配置。"
    cmp -s -- "$file" "$temp/original" || err "入站配置已由其他进程修改，请重试。"
    mv -f -- "$candidate" "$file" || return 1
    socks5_restart_or_restore "$temp" "$file" "$file" || return 1
    printf '%s：SOCKS5 配置已应用（%s）。\n' "$name" "$action"
)

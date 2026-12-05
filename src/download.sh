get_latest_version() {
    case $1 in
    core)
        name=$is_core_name
        url="https://api.github.com/repos/${is_core_repo}/releases/latest?v=$RANDOM"
        ;;
    caddy)
        name="Caddy"
        url="https://api.github.com/repos/$is_caddy_repo/releases/latest?v=$RANDOM"
        ;;
    esac
    latest_ver=$(_wget -qO- $url | grep tag_name | grep -E -o 'v([0-9.]+)')
    [[ ! $latest_ver ]] && {
        err "获取 ${name} 最新版本失败."
    }
    unset name url
}
download() {
    latest_ver=$2
    [[ ! $latest_ver ]] && get_latest_version "$1"
    if [[ $1 == core ]]; then
        download_core "$latest_ver"
        return
    fi
    # tmp dir
    tmpdir=$(mktemp -u)
    [[ ! $tmpdir ]] && {
        tmpdir=/tmp/tmp-$RANDOM
    }
    mkdir -p $tmpdir
    case $1 in
    caddy)
        name="Caddy"
        tmpfile=$tmpdir/caddy.tar.gz
        # https://github.com/caddyserver/caddy/releases/download/v2.6.4/caddy_2.6.4_linux_amd64.tar.gz
        link="https://github.com/${is_caddy_repo}/releases/download/${latest_ver}/caddy_${latest_ver:1}_linux_${is_arch}.tar.gz"
        download_file
        tar zxf $tmpfile -C $tmpdir
        cp -f $tmpdir/caddy $is_caddy_bin
        chmod +x $is_caddy_bin
        ;;
    esac
    rm -rf $tmpdir
    unset latest_ver
}
download_file() {
    if ! _wget -t 5 -c $link -O $tmpfile; then
        rm -rf $tmpdir
        err "\n下载 ${name} 失败.\n"
    fi
}

# Validate the candidate against the installed configuration before replacing the kernel.
download_core() (
    umask 077
    local version=$1 staging candidate
    local archive=${is_core}-${version:1}-linux-${is_arch}.tar.gz
    [[ $version =~ ^v[0-9]+(\.[0-9]+)+([.-][A-Za-z0-9.-]+)?$ ]] || err "无效的内核版本。"
    staging=$(mktemp -d "$is_core_dir/bin/.core-update.XXXXXXXX") || return 1
    trap 'rm -rf -- "$staging"' EXIT
    wget -t 5 -q "https://github.com/$is_core_repo/releases/download/$version/$archive" -O "$staging/core.tar.gz" ||
        err "下载内核 $version 失败。"
    tar zxf "$staging/core.tar.gz" --strip-components=1 -C "$staging" "${archive%.tar.gz}/$is_core" ||
        err "无法解包内核 $version。"
    candidate=$staging/$is_core
    chmod +x "$candidate" || return 1
    "$candidate" check -c "$is_config_json" -C "$is_conf_dir" ||
        err "新内核未通过现有配置检查，已保留当前内核。"
    cp -p -- "$is_core_bin" "$staging/previous" || return 1
    mv -f -- "$candidate" "$is_core_bin" || return 1
    if [[ $is_core_stop ]]; then
        return 0
    fi
    load systemd.sh
    if ! restart_core_checked; then
        if ! mv -f -- "$staging/previous" "$is_core_bin"; then
            trap - EXIT
            err "内核恢复失败，原内核位于 $staging/previous"
        fi
        restart_core_checked >/dev/null 2>&1 || err "已恢复内核，但原服务未能启动。"
        err "新内核启动失败，已恢复原内核。"
    fi
)

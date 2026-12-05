# sing-box

# 安装和更新

新 VPS 如只需要一个 VLESS+Reality 入站和一个 SOCKS5 落地，请用 root 运行以下命令。安装完成后会提示输入 B 的地址、端口和可选认证。

```sh
wget -qO deploy-singbox.sh https://raw.githubusercontent.com/zooyun/singbox/main/deploy-singbox.sh && sh deploy-singbox.sh
```

新安装，在 VPS A 上以 root 运行：

```bash
wget -O install.sh https://raw.githubusercontent.com/zooyun/singbox/main/install.sh
bash install.sh
```

已有脚本管理的 VPS A，使用 fork 的安装脚本执行原地迁移。此操作只替换管理脚本，保留现有内核、入站配置、服务和 Caddy 配置。

```bash
wget -O install.sh https://raw.githubusercontent.com/zooyun/singbox/main/install.sh
bash install.sh --upgrade-script
```

- `sing-box update sh` 从本仓库的 `main` 更新管理脚本，指定版本可用 `sing-box update sh v1.21`（需要仓库已有该标签）。`sing-box reinstall` 同样只重装管理脚本。
- `sing-box update core` 独立从 [SagerNet/sing-box](https://github.com/SagerNet/sing-box/releases) 更新内核。脚本会用新内核检查当前配置，检查失败则保留原内核。

# SOCKS5 落地

也可以运行 `sing-box`，选择「2) 更改配置」和目标 VLESS+Reality 入站，再选「6) 添加／修改 SOCKS5 落地」，按提示输入地址、端口和可选认证。

在 VPS A 上运行 `sing-box info` 获取已有 VLESS+Reality 入站的完整文件名。以下示例把经过该入站的 TCP 和 UDP 流量都发给 B 上的 SOCKS5 服务。

```bash
sing-box socks5 set VLESS-REALITY-443.json b.example.net 1080
sing-box socks5 set VLESS-REALITY-34443.json c.example.net 1080
sing-box socks5 status VLESS-REALITY-443.json
sing-box socks5 test VLESS-REALITY-443.json
```

可以省略地址和端口并按提示输入。用户名留空即无认证，有认证时密码不会回显。每个 VLESS+Reality 入站独立绑定一个 SOCKS5。多个入站可以使用不同落地，也可以填写同一地址和端口，各自保留认证设置。对同一入站重新运行 `set` 即可更换该入站的落地。未绑定的入站沿用原有路由，默认直连。

- `off` 关闭指定入站的落地并恢复原路由，保留 B 的设置。使用 `on` 启用该绑定，使用 `remove` 删除设置。上述命令均需附上入站文件名。
- `test` 检查 sing-box 配置，并从 A 通过 B 发出 HTTPS 请求来显示出口 IP。要验证整条链路，可在客户端连接 A 的该 Reality 节点后查询出口 IP。
- B 须能从 A 访问。B 须支持 SOCKS5 UDP 转发才能承载 UDP。启用绑定后，B 不可用时该入站的流量会失败，且不会回退到直连。A 连接 B 时直接使用系统路由，因此请让 B 使用其自身网络出站。
- 配置随入站文件保存在 `/etc/sing-box/conf/`，包含明文 SOCKS5 凭据，文件权限为 `0600`。升级脚本会保留旧绑定及其启用状态，无需重新输入凭据。修改落地设置或重建已绑定的入站时会在配置校验通过后更新旧标签。删除入站会一并删除绑定。
- 使用官方 sing-box 1.12 或更新版本。设置功能使用系统的 `flock`、`ip`（iproute2）和 `getent`，测试功能另用 `curl`。如果合并后有更靠前的规则可能匹配已绑定入站，或者 SOCKS5 会成为默认出站，脚本会保留原配置并提示检查路由。

# 许可与归属

此项目源自 [233boy/sing-box](https://github.com/233boy/sing-box)，基于 GPL-3.0 发布。原始代码归原作者及贡献者所有。zooyun/singbox 修改了管理脚本及文档，新增 SOCKS5 落地管理。详见 [LICENSE](LICENSE)。

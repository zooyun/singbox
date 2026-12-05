# 介绍

最好用的 sing-box 一键安装脚本 & 管理脚本

# 特点

- 快速安装
- 无敌好用
- 零学习成本
- 自动化 TLS
- 简化所有流程
- 兼容 sing-box 命令
- 强大的快捷参数
- 支持所有常用协议
- 一键添加 VLESS-REALITY (默认)
- 一键添加 TUIC
- 一键添加 Trojan
- 一键添加 Hysteria2
- 一键添加 AnyTLS
- 一键添加 Shadowsocks 2022
- 一键添加 VMess-(TCP/HTTP/QUIC)
- 一键添加 VMess-(WS/H2/HTTPUpgrade)-TLS
- 一键添加 VLESS-(WS/H2/HTTPUpgrade)-TLS
- 一键添加 Trojan-(WS/H2/HTTPUpgrade)-TLS
- 一键启用 BBR
- 一键更改伪装网站
- 一键更改 (端口/UUID/密码/域名/路径/加密方式/SNI/等...)
- 还有更多...

# 设计理念

设计理念为：**高效率，超快速，极易用**

脚本基于作者的自身使用需求，以 **多配置同时运行** 为核心设计

并且专门优化了，添加、更改、查看、删除、这四项常用功能

你只需要一条命令即可完成 添加、更改、查看、删除、等操作

例如，添加一个配置仅需不到 1 秒！瞬间完成添加！其他操作亦是如此！

脚本的参数非常高效率并且超级易用，请掌握参数的使用

# 安装和更新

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

在 VPS A 上运行 `sing-box info` 获取已有 VLESS+Reality 入站的完整文件名。以下示例把经过该入站的 TCP 和 UDP 流量都发给 B 上的 SOCKS5 服务。

```bash
sing-box socks5 set VLESS-REALITY-443.json b.example.net 1080
sing-box socks5 status VLESS-REALITY-443.json
sing-box socks5 test VLESS-REALITY-443.json
```

可以省略地址和端口并按提示输入。用户名留空即无认证，有认证时密码不会回显。脚本同时只保存一个落地绑定。要更换 B，对同一入站重新运行 `set`。要绑定另一个入站，请先对原入站执行 `remove`。

- `off` 关闭落地并恢复原路由，保留 B 的设置。使用 `on` 启用原绑定，使用 `remove` 删除设置。上述命令均需附上入站文件名。
- `test` 检查 sing-box 配置，并从 A 通过 B 发出 HTTPS 请求来显示出口 IP。要验证整条链路，可在客户端连接 A 的该 Reality 节点后查询出口 IP。
- B 须能从 A 访问。B 须支持 SOCKS5 UDP 转发才能承载 UDP，B 不可用时匹配流量会失败。A 连接 B 时直接使用系统路由，因此请让 B 使用其自身网络出站。
- 配置随入站文件保存在 `/etc/sing-box/conf/`，包含明文 SOCKS5 凭据，文件权限为 `0600`。修复或修改 Reality 入站、更新脚本和内核时保留绑定。删除入站会一并删除绑定。
- 使用官方 sing-box 1.12 或更新版本。设置功能使用系统的 `flock`、`ip`（iproute2）和 `getent`，测试功能另用 `curl`。如合并后的配置有排在落地规则之前的自定义规则，脚本会保留原配置并提示检查路由顺序。

# 帮助

使用：`sing-box help`

```
sing-box script v1.21 by zooyun
Usage: sing-box [options]... [args]...

基本:
   v, version                                      显示当前版本
   ip                                              返回当前主机的 IP
   pbk                                             同等于 sing-box generate reality-keypair
   get-port                                        返回一个可用的端口
   ss2022                                          返回一个可用于 Shadowsocks 2022 的密码

一般:
   a, add [protocol] [args... | auto]              添加配置
   c, change [name] [option] [args... | auto]      更改配置
   d, del [name]                                   删除配置**
   i, info [name]                                  查看配置
   qr [name]                                       二维码信息
   url [name]                                      URL 信息
   log                                             查看日志
更改:
   full [name] [...]                               更改多个参数
   id [name] [uuid | auto]                         更改 UUID
   host [name] [domain]                            更改域名
   port [name] [port | auto]                       更改端口
   path [name] [path | auto]                       更改路径
   passwd [name] [password | auto]                 更改密码
   key [name] [Private key | auto] [Public key]    更改密钥
   method [name] [method | auto]                   更改加密方式
   sni [name] [ ip | domain]                       更改 serverName
   new [name] [...]                                更改协议
   web [name] [domain]                             更改伪装网站

进阶:
   socks5 {set|on|off|status|test|remove} 入站         管理 SOCKS5 落地
   dns [...]                                       设置 DNS
   dd, ddel [name...]                              删除多个配置**
   fix [name]                                      修复一个配置
   fix-all                                         修复全部配置
   fix-caddyfile                                   修复 Caddyfile
   fix-config.json                                 修复 config.json
   import                                          导入 sing-box/v2ray 脚本配置

管理:
   un, uninstall                                   卸载
   u, update [core | sh | caddy] [ver]             更新
   U, update.sh                                    更新脚本
   s, status                                       运行状态
   start, stop, restart [caddy]                    启动, 停止, 重启
   t, test                                         测试运行
   reinstall                                       重装管理脚本

测试:
   debug [name]                                    显示一些 debug 信息, 仅供参考
   gen [...]                                       同等于 add, 但只显示 JSON 内容, 不创建文件, 测试使用
   no-auto-tls [...]                               同等于 add, 但禁止自动配置 TLS, 可用于 *TLS 相关协议
其他:
   bbr                                             启用 BBR, 如果支持
   bin [...]                                       运行 sing-box 命令, 例如: sing-box bin help
   [...] [...]                                     兼容绝大多数的 sing-box 命令, 例如: sing-box generate uuid
   h, help                                         显示此帮助界面

谨慎使用 del, ddel, 此选项会直接删除配置; 无需确认
反馈问题) https://github.com/zooyun/singbox/issues
文档(doc) https://github.com/zooyun/singbox#readme
```

# 许可与归属

此项目源自 [233boy/sing-box](https://github.com/233boy/sing-box)，基于 GPL-3.0 发布。原始代码归原作者及贡献者所有。zooyun/singbox 修改了管理脚本及文档，新增 SOCKS5 落地管理。详见 [LICENSE](LICENSE)。

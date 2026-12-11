# IP TLS Proxy 一键部署

适用于精简 Debian 13 或 Ubuntu 24.04／26.04 的 x86_64 和 ARM64 服务器。使用者需有 root 或 sudo 权限。安装器导入预构建 Docker 镜像，面板、Nginx 和 Certbot 共用一个容器。

在 SSH 终端粘贴一行即可启动配置向导。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/mujiu9178/ip-tls-proxy-panel-install/main/install.sh)
```

依次填写访客入口 IP 或域名、访客 HTTPS 端口（默认 8443）、被反代的 HTTPS 域名、管理面板端口（默认 8080）和证书邮箱。需要公网访问管理面板时，将面板监听地址填为 `*`，并将面板端口在安全组中仅放行给管理员的来源 IP。面板地址为 `http://服务器公网IP:面板端口/`。首次安装的管理密码会显示在终端。

向公网放行 TCP 80 和访客 HTTPS 端口。TCP 80 用于签发和续期证书。使用域名作为访客入口时，将其 DNS 记录指向服务器。

安装目录为 `/opt/ip-tls-proxy-panel`。重复执行同一命令可以更新或重新配置，继续使用现有密码、证书和数据卷。

[下载预构建镜像](https://github.com/mujiu9178/ip-tls-proxy-panel-install/releases)

# Nginx

可选官方稳定版（默认）或主线版，均支持静态网站、HTTPS、反向代理和 FastCGI。需要 Brotli 或 LuaJIT 时可选用 OpenResty。

Nginx 使用宿主机网络，初始配置不占用 TCP 端口 80 和 443。创建站点时请选择空闲的宿主机端口。容器与面板采用相同的网站和 PHP 套接字路径，站点证书、ACME 验证目录和访问认证文件均以只读方式挂载。

首次安装从镜像提取 `mime.types` 和 `fastcgi_params` 到 `docker/apps/<实例名>/conf/`。可在工作台调整 `nginx.conf`、检查配置、平滑重载并查看 `logs/error.log`。反向代理的连接、读取和发送超时均默认为 60 秒。额外的 HTTP 指令可写入 `conf/custom.d/*.conf`。面板管理 `conf/` 下的 `sites-available` 与 `sites-enabled`，升级时保留已有配置。

## 运行状态与 HTTPS 防护

工作台通过容器内的专用 Unix 套接字读取 `stub_status` 的 7 项连接与请求指标。已有的托管实例重载一次即可启用。如果使用自定义主配置，请先在 `http` 块内用 `include` 引入 `conf/armilore-http.conf` 的绝对路径，再重载。

HTTPS 防护默认关闭。开启防窜站或拒绝默认 TLS 握手会占用 443 端口的默认 HTTPS 监听，请先取消该端口上已有的默认站点设置。仅开启防窜站时使用独立的自签名证书，拒绝握手时不发送证书。自定义端口开关控制 HTTP 跳转是否使用站点配置的 HTTPS 端口。

实例将设置保存在 `conf/.https-guard.json`，默认监听配置位于 `conf/sites-enabled/00-default-https.conf`。变更后会执行 `nginx -t` 并平滑重载，任一步骤失败都会恢复原文件。

# Nginx

可选官方稳定版（默认）或主线版，均支持静态网站、HTTPS、反向代理和 FastCGI。需要 Brotli 或 LuaJIT 时可选用 OpenResty。

Nginx 使用宿主机网络，初始配置不监听端口。创建站点时请选择空闲的宿主机端口。容器与面板采用相同的网站和 PHP 套接字路径，站点证书、ACME 验证目录和访问认证文件均以只读方式挂载。

首次安装从镜像提取 `mime.types` 和 `fastcgi_params` 到 `docker/apps/<实例名>/conf/`。可在工作台调整 `nginx.conf`、检查配置、平滑重载并查看 `logs/error.log`。额外的 HTTP 指令可写入 `conf/custom.d/*.conf`。面板负责管理 `conf/` 下的 `sites-available` 与 `sites-enabled`，升级时保留已有配置。

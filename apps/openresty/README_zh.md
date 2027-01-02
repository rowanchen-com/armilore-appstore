# OpenResty

Armilore 的 OpenResty 镜像内置 LuaJIT 和 5 个预编译动态模块。默认选中 Brotli 压缩和 GeoIP2，还可启用 RTMP、WebDAV 扩展和 HTTP 响应正文替换。使用 GeoIP2 查询时需自行提供兼容的数据库。

创建网站时选择此实例。容器使用宿主机网络，默认在所有网卡监听 HTTP 80 和 HTTPS 443。可指定绑定地址和两个不同的端口。网站目录默认为安装目录下的 `sites/`，安装时可指定不含符号链接的绝对路径。网站目录、证书、ACME 验证文件、访问认证文件、缓存及 PHP 套接字在面板和容器中使用相同绝对路径。

首次安装从镜像提取 `mime.types` 和 `fastcgi_params`。额外的 HTTP 指令可写入 `docker/apps/<实例名>/conf/custom.d/*.conf`。可在工作台编辑实例目录下的 `conf/nginx.conf`、查看 `logs/error.log`。反向代理的连接、读取和发送超时均默认为 60 秒。

## 动态模块与运行状态

可在安装时选择模块，也可在工作台调整。实例根据镜像中的 `manifest.json` 生成 `conf/modules-enabled/armilore.conf`，重建容器后保留选择。停用 Brotli 会注释掉主配置中托管的压缩参数，再次启用时恢复。如站点或自定义配置引用了待停用的模块，请先移除相应指令。

旧版镜像需先升级到包含模块清单的版本才能切换模块。已有的托管配置重载一次即可通过容器内的专用 Unix 套接字读取 `stub_status` 的 7 项指标。如果使用自定义主配置，请在文件开头用 `include` 引入 `conf/modules-enabled/*.conf`，在 `http` 块内引入 `conf/armilore-http.conf`，两处均使用绝对路径。

## HTTPS 防护

HTTPS 防护默认关闭。开启防窜站或拒绝默认 TLS 握手会占用所设 HTTPS 端口的默认监听，请先取消该端口上已有的默认站点设置。仅开启防窜站时使用独立的自签名证书，拒绝握手时不发送证书。自定义端口开关控制 HTTP 跳转是否使用站点配置的 HTTPS 端口。

实例将设置保存在 `conf/.https-guard.json`，默认监听配置位于 `conf/sites-enabled/00-default-https.conf`。模块与防护设置变更后会执行 `nginx -t` 并平滑重载，任一步骤失败都会恢复原文件。

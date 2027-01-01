# OpenResty

Armilore 的 OpenResty 镜像内置 LuaJIT、Brotli 压缩和 GeoIP2 模块。使用 GeoIP2 查询时需自行提供兼容的数据库。

创建网站时选择此实例。容器使用宿主机网络，站点监听端口需空闲。初次安装不会创建占用 80 端口的默认网站。网站目录、证书、ACME 验证文件、访问认证文件、缓存及 PHP 套接字在面板和容器中使用相同绝对路径。

首次安装从镜像提取 `mime.types` 和 `fastcgi_params`。面板管理站点配置，额外的 HTTP 指令可写入 `docker/apps/<实例名>/conf/custom.d/*.conf`。可在工作台编辑实例目录下的 `conf/nginx.conf`、查看 `logs/error.log`，并在检查配置后平滑重载。升级时保留已有配置。

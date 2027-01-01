# PHP-FPM

支持 PHP 8.4、8.5 和 8.6。使用不同的实例名即可让多个版本同时运行。镜像预装 Composer、PIE、MySQL 和 PostgreSQL 驱动、GD、Redis 与 Imagick 等扩展。

在网站的 PHP 设置中选择实例。FPM 仅监听 `docker/run/php/<实例名>/php-fpm.sock`，容器使用宿主机网络，可访问仅绑定宿主机回环地址的数据库。网站目录与 Web 引擎中的路径一致。

可在工作台编辑 `docker/apps/<实例名>/` 下的 `conf/php.ini` 和 `conf/php-fpm.d/www.conf`。PHP 先加载镜像的扩展配置，再读取 `conf/conf.d/*.ini`，后加载的设置可能覆盖主配置。重载前请检查配置，错误日志位于 `logs/php-fpm.log`。

升级保留已有配置。跨版本迁移时可先安装新实例，切换网站的运行环境后再移除旧实例。

# PHP-FPM

支持 PHP 8.4、8.5 和 8.6。使用不同的实例名即可让多个版本同时运行。镜像预装 Composer 和 PIE。

在网站的 PHP 设置中选择实例。FPM 仅监听 `docker/run/php/<实例名>/php-fpm.sock`，容器使用宿主机网络，可访问仅绑定宿主机回环地址的数据库。网站目录与 Web 引擎中的路径一致。

## 选择扩展

镜像始终启用 OPcache、PDO MySQL、MySQLi、PDO PostgreSQL、mbstring、GD、zip、intl、bcmath 和 exif。三个 PHP 版本的默认模板均额外启用 sockets、SOAP、XSL、calendar、gettext、pcntl、shmop、sysvsem、Redis 和 Imagick。也可选择 WordPress、Laravel、Flarum、PbootCMS、SeaCMS、Typecho 或开发调试模板，再按需调整。选择 PHP 8.6 时，面板会跳过模板中不兼容的扩展。清空可选项后，仅保留必装扩展和 PHP 内置模块。

工作台显示 PHP 实际加载的模块，区分官方内置、官方核心、官方预编译、第三方预编译和自定义 PIE 扩展。启用预编译扩展时，面板会在 `docker/apps/<实例名>/` 下写入 `conf/extensions-enabled/10-<扩展名>.ini`，停用时移除该文件。面板先检查 PHP-FPM 配置和模块加载情况，再平滑重载。重建容器后仍保留选择。自定义 INI 请放在最后扫描的 `conf/conf.d/`，避免在此重复启用同一模块。

## 自定义 PIE 包

请输入可信的 `vendor/package` 包名。如果镜像已提供该包且当前版本支持，就直接切换预编译扩展。其他包需要网络连接、Docker BuildKit 和兼容的编译环境。每个包须提供一个独立且可正常加载的 PHP 模块。构建会运行第三方代码，可能耗时数分钟。

实例在 `.env` 中保存包名，在 `.armilore-pie/Dockerfile` 中保存构建步骤。Docker 构建时仅接收该文件。Compose 通过自动生成的覆盖配置切换到本地镜像 `armilore-php-<实例名>:<版本>-fpm`。变更自定义包会重建容器，网站请求可能短暂中断。移除最后一个包后切回基础镜像。校验失败时恢复原配置和镜像。需要离线恢复时，请保留本地镜像。

## 配置与升级

可在工作台编辑 `conf/php.ini` 和 `conf/php-fpm.d/www.conf`。错误日志位于 `logs/php-fpm.log`。升级尚无扩展目录的旧实例时，请刷新 Compose 模板以补齐挂载。升级会保留配置，并为目标镜像重新构建自定义包。跨版本迁移前请检查扩展兼容性，可先安装新实例，切换网站的运行环境后再移除旧实例。

# MariaDB

Docker Compose 默认使用 `mariadb:11.8.10`，监听 `127.0.0.1:3306`，也可选择 `12.3.4` 或 `13.1.2`。若端口已占用，请改用其他空闲端口。

仅在 `docker/apps/<instance>/data/` 为空时初始化数据库和 `root` 密码。修改 `conf/my.cnf` 后请重启实例。跨系列迁移请使用逻辑备份。

安装时可设置 InnoDB 缓冲池、最大连接数和数据包上限。工作台直接修改 `conf/my.cnf`，实例运行时使用 `mariadbd --verbose --help` 检查配置。镜像健康检查确认可连接且 InnoDB 已初始化。

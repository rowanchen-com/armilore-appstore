# MariaDB (Docker)

容器化多实例 MariaDB 数据库（11.4 LTS / 10.11 LTS），默认映射 `3307` 端口，可与宿主机原生 MySQL 或容器化 MySQL 完全隔离并同时运行。

## 共存说明

- 宿主机原生安装的 MySQL 与 MariaDB 在 Debian/Ubuntu 下因共享系统目录和 `3306` 端口而互斥；
- 使用容器部署 MariaDB (Docker) 时，数据目录、配置文件与映射端口完全独立，可与任意原生或容器数据库并存。

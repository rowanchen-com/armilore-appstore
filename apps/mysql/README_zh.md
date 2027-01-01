# MySQL

Docker Compose 使用 `mysql:8.4.13`（8.4 LTS），默认监听 `127.0.0.1:3306`。请为每个实例选择空闲端口。

仅在 `docker/apps/<instance>/data/` 为空时设置 `root` 密码并创建可选的初始数据库。修改 `conf/my.cnf` 后请重启实例。

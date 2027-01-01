# MongoDB

Docker Compose 使用 `mongo:9.0.9`，默认监听 `127.0.0.1:27017`。首次初始化时在 `admin` 数据库创建 `root` 账号。

数据保存在 `docker/apps/<instance>/data/`。修改 `conf/mongod.conf` 后请重启实例。复用已有数据时请使用原密码。

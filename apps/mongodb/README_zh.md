# MongoDB

Docker Compose 使用 `mongo:9.0.9`，默认监听 `127.0.0.1:27017`。首次初始化时在 `admin` 数据库创建指定的管理员账号（默认 `root`）。

数据保存在 `docker/apps/<instance>/data/`。修改 `conf/mongod.conf` 后请重启实例。复用已有数据时请使用原用户名和密码。

安装表单和工作台均可设置 WiredTiger 缓存（GiB）、最大连接数、性能分析模式、慢操作阈值（毫秒）和日志级别。在调优表单中清空缓存或连接上限可恢复自动分配。分析全部操作会增加负载，也可能记录敏感查询。实例运行时，工作台使用 `mongod --outputConfig` 检查配置，健康检查通过 `mongosh` 发送 `ping`。

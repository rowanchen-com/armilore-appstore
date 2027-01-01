# Memcached

Docker Compose 使用 `memcached:1.6.47`，默认监听 `127.0.0.1:11211`。仅向本机开放 TCP 端口，无密码认证。重启后缓存清空。

可在实例设置中调整内存、线程数和连接上限。Compose 文件位于 `docker/apps/<instance>/`。

# Portainer CE

通过 Docker Compose 部署 Portainer CE，挂载宿主机 `/var/run/docker.sock` 与数据卷 `docker/apps/<实例名>/data`。

## 使用说明

首次启动后请尽快访问 Web UI 初始化管理员密码（超时未初始化需重启容器）。

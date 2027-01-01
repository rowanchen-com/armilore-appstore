# DBX

通过 Docker Compose 使用 `t8y2/dbx:0.6.86` 部署数据库管理客户端。默认仅监听 `127.0.0.1:4224`，数据目录位于 `docker/apps/dbx/`。

## 使用说明

需要可用的 Docker 引擎和 Compose 插件。设置访问密码后再提供外部访问。更新前备份 `data/` 和 `backups/`，镜像回退不会还原数据库数据。

## 目录

`data/` 存放应用数据，`backups/` 存放导出文件，`logs/` 存放日志。卸载保留这些挂载目录。

# Nginx

默认在本机编译源码。标准组合可选择预编译包，扩展组合需要本机编译，包含 DAV, cache purge, image filter。升级默认沿用原模块组合。

独立版安装在 `server/nginx/`。系统版接入 Debian 或 Ubuntu 的 Nginx。两种方式共用 `templates/site.conf.tmpl`。

## 使用说明

在网站页选择实际运行的服务。避免两个实例绑定同一地址和端口。系统版可选装 ModSecurity 与 OWASP CRS。配置变更前先备份自定义文件。

## 目录

独立版使用安装根目录下的 `server/`。系统版沿用系统路径。切换管理入口不会迁移已有配置或替换系统服务。

# PHP

默认在本机编译源码。标准组合可选择预编译包，扩展组合需要本机编译，包含 AVIF, LiteSpeed, systemd。升级默认沿用原模块组合。

支持多个 PHP-FPM 版本共存和 PIE 扩展管理。

独立版首次安装时将 `defaults/php.ini` 或对应版本的同名覆盖文件写入 `etc/conf.d/99-armilore.ini`。重新安装或升级会保留现有文件。

## 使用说明

安装时选择 PHP 版本。建站时核对 FPM 套接字。卸载前迁移依赖该版本的站点，并备份配置和自定义扩展。

## 目录

安装目录为 `<root>/server/php/`。

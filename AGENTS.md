# Armilore 应用商店协作约定

- 本仓库为 `armilore/appstore`，维护 Compose 清单、生命周期脚本、调优表单和 Rust 校验器。面板归 `armilore/armilore`，定制镜像归 `armilore/containers`。
- 应用的 `kind` 与 `deployment` 均为 `container`，用能力声明功能。应用 ID、显示名、实例名和挂载目录保持简洁。
- 新增版本前核实官方稳定标签、amd64 与 arm64 支持及镜像来源。定制镜像先发布为可公开拉取的双架构镜像，再更新商店。
- 持久数据放在 `docker/apps/<instance>`，Web 与 FastCGI 共享目录使用一致的绝对路径。配置检查与重载必须校验项目归属。
- 删除应用或更换契约时同步清理共享资源、校验器、测试和 CI，保留第三方署名与许可。保持面板版本约束。
- 普通推送不触发 Actions。面向 main 的 PR 自动校验，手动在 main 运行 CI 可生成离线包。商店不创建 Release，不跨仓写入。
- 本地默认只做静态检查，构建和测试交给 GitHub Actions。

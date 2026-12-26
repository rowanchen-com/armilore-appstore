# Elasticsearch

官方发行包和内置 JDK，单节点本机访问，使用 elastic 账号认证。

## 独立安装

默认版本 `9.6.0` · `127.0.0.1:9200` · `armilore-elasticsearch.service`

安装时设置 elastic 引导密码。若自行轮换密码，同步更新仅 root 可读的 conf/client.curl，否则就绪检查会失败。

## 维护

停机备份包含数据、配置和凭据。请保护备份目录。恢复时填写任务输出的同版本归档文件名，保留旁边的 .sha256 校验文件。

卸载保留数据和配置。保留数据后应重装原版本并沿用原凭据。 `<root>/server/elasticsearch/`

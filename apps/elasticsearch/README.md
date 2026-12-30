# Elasticsearch

Single-node upstream distribution with the bundled JDK, loopback HTTP and elastic authentication.

## Standalone installation

Default version `9.6.0` · `127.0.0.1:9200` · `armilore-elasticsearch.service`

Installation sets the elastic bootstrap password. Update the root-only conf/client.curl after a password rotation to keep authenticated readiness checks working.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/elasticsearch/`

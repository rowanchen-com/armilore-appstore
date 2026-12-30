# OpenSearch

Single-node local access with the security plugin disabled. All local users have read and write access. Trusted hosts only.

## Standalone installation

Default version `3.10.1` · `127.0.0.1:9200` · `armilore-opensearch.service`

Do not expose the local endpoint through a public proxy. The installation requires explicit confirmation that all local users are trusted.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/opensearch/`

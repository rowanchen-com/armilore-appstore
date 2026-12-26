# Go

Install the Go toolchain from the configured distribution repository.

## Managed projects

After installing the runtime, prepare a project folder on the runtimes page. Upload trusted files and dependencies under `server/projects/golang/<name>/`. The default entry is `server`. The systemd dynamic user needs read and directory traversal permissions and an executable Linux binary. Use the directory in `STATE_DIRECTORY` for persistent writes.

Deploy with the entry filename and port. The application must honor `HOST=127.0.0.1` and `PORT`. Verify the listener and logs before configuring a reverse proxy. A failed startup check attempts to restore the previous unit, leaving uploaded files unchanged. Unmanage all projects before uninstalling the runtime.

## Platforms

Uses APT on Debian or Ubuntu. Available versions depend on the configured repositories.

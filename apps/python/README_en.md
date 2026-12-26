# Python

Install the Python 3 runtime from the distribution repository.

## Managed projects

After installing the runtime, prepare a project folder on the runtimes page. Upload trusted files and dependencies under `server/projects/python/<name>/`. The default entry is `app.py`. The service prefers .venv/bin/python when available. The systemd dynamic user needs read and directory traversal permissions. Use the directory in `STATE_DIRECTORY` for persistent writes.

Deploy with the entry filename and port. The application must honor `HOST=127.0.0.1` and `PORT`. Verify the listener and logs before configuring a reverse proxy. A failed startup check attempts to restore the previous unit, leaving uploaded files unchanged. Unmanage all projects before uninstalling the runtime.

## Platforms

Uses APT on Debian or Ubuntu. Available versions depend on the configured repositories.

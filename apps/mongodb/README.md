# MongoDB

Docker Compose runs `mongo:9.0.9` on `127.0.0.1:27017` by default. On first initialization, the image creates the chosen administrator (default `root`) in the `admin` database.

Data lives in `docker/apps/<instance>/data/`. Restart after editing `conf/mongod.conf`. Reusing data requires the existing username and password.

Set the WiredTiger cache in GiB, maximum connections, profiler mode, slow operation threshold in milliseconds and log verbosity in the installation form or workbench. Clear the cache or connection limit in tuning to restore automatic sizing. Profiling all operations adds overhead and may record sensitive queries. The workbench checks the file with `mongod --outputConfig` on a running instance. The health check uses `mongosh` to ping the server.

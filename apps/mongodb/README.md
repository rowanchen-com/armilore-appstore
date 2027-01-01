# MongoDB

Docker Compose runs `mongo:9.0.9` on `127.0.0.1:27017` by default. On first initialization, the image creates `root` in the `admin` database.

Data lives in `docker/apps/<instance>/data/`. Restart after editing `conf/mongod.conf`. Reusing data requires the existing password.

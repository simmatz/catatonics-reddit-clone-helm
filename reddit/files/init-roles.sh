#!/bin/bash
set -euo pipefail

# Runs once, only when the reddit_db volume is first initialized (official postgres
# image behavior for /docker-entrypoint-initdb.d). Creates a schema + migration role
# (DDL, used by Liquibase) + runtime role (DML only, used by the app) per service, so
# a compromised/buggy app can never touch schema structure.

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
    -- reddit-api
    CREATE ROLE reddit_migrator WITH LOGIN PASSWORD '$REDDIT_MIGRATOR_PASSWORD';
    CREATE ROLE reddit_app WITH LOGIN PASSWORD '$REDDIT_APP_PASSWORD';
    CREATE SCHEMA IF NOT EXISTS reddit AUTHORIZATION reddit_migrator;

    GRANT USAGE ON SCHEMA reddit TO reddit_app;
    ALTER DEFAULT PRIVILEGES FOR ROLE reddit_migrator IN SCHEMA reddit
        GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO reddit_app;
    ALTER DEFAULT PRIVILEGES FOR ROLE reddit_migrator IN SCHEMA reddit
        GRANT USAGE, SELECT ON SEQUENCES TO reddit_app;
EOSQL

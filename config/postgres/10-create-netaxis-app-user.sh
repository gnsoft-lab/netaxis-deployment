#!/usr/bin/env bash
set -Eeuo pipefail
set +x

# Runs once when PostgreSQL initializes a new, empty data directory.
# POSTGRES_USER is the bootstrap superuser. NETAXIS_DB_USER is the restricted
# application role that owns only this NetAxis database and its public schema.

: "${POSTGRES_USER:?POSTGRES_USER must be set by the PostgreSQL image}"
: "${POSTGRES_DB:?POSTGRES_DB must be set by the PostgreSQL image}"
: "${NETAXIS_DB_USER:?NETAXIS_DB_USER must be configured}"
: "${NETAXIS_DB_PASSWORD:?NETAXIS_DB_PASSWORD must be configured}"

role_pattern='^[a-z_][a-z0-9_]{0,62}$'
[[ "$POSTGRES_USER" =~ $role_pattern ]] ||
    { printf 'Invalid PostgreSQL bootstrap role name.\n' >&2; exit 1; }
[[ "$NETAXIS_DB_USER" =~ $role_pattern ]] ||
    { printf 'Invalid NetAxis PostgreSQL role name.\n' >&2; exit 1; }
[[ "$POSTGRES_DB" =~ $role_pattern ]] ||
    { printf 'Invalid NetAxis database name.\n' >&2; exit 1; }
[[ "$POSTGRES_USER" != "$NETAXIS_DB_USER" ]] ||
    { printf 'Bootstrap and application database roles must be different.\n' >&2; exit 1; }
[[ "$NETAXIS_DB_PASSWORD" =~ ^[a-fA-F0-9]{64}$ ]] ||
    { printf 'NetAxis database password must be exactly 64 hexadecimal characters.\n' >&2; exit 1; }

# psql \getenv transfers the password from the environment into a psql
# variable without putting it in the psql command-line arguments.
# The password is interpolated into the CREATE ROLE statement, so ensure
# PostgreSQL statement logging does not expose initialization statements.
psql --no-psqlrc --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
    --set=ON_ERROR_STOP=1 <<'SQL'
\getenv netaxis_db_user NETAXIS_DB_USER
\getenv netaxis_db_password NETAXIS_DB_PASSWORD
\getenv netaxis_database POSTGRES_DB

CREATE ROLE :"netaxis_db_user"
    WITH LOGIN PASSWORD :'netaxis_db_password'
    NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;

ALTER DATABASE :"netaxis_database" OWNER TO :"netaxis_db_user";
ALTER SCHEMA public OWNER TO :"netaxis_db_user";
GRANT CONNECT, TEMPORARY, CREATE ON DATABASE :"netaxis_database" TO :"netaxis_db_user";
GRANT USAGE, CREATE ON SCHEMA public TO :"netaxis_db_user";
SQL

unset NETAXIS_DB_PASSWORD
printf 'Created restricted NetAxis database role and assigned database/schema ownership.\n'

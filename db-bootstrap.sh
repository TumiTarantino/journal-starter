#!/bin/bash
set -e

apt update
apt upgrade -y

apt install -y postgresql postgresql-contrib

systemctl enable postgresql
systemctl start postgresql


sudo -u postgres psql <<EOF

CREATE USER journal_user WITH PASSWORD 'YOUR_PASSWORD';

CREATE DATABASE career_journal
OWNER journal_user;

GRANT ALL PRIVILEGES ON DATABASE career_journal
TO journal_user;

EOF


# Allow PostgreSQL connections from API subnet
sed -i "s/^#listen_addresses = 'localhost'/listen_addresses = '*'/" \
/etc/postgresql/*/main/postgresql.conf


echo "host career_journal journal_user 10.0.1.0/24 scram-sha-256" \
>> /etc/postgresql/*/main/pg_hba.conf


systemctl restart postgresql

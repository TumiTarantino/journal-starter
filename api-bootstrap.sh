#!/bin/bash
set -e

apt update
apt upgrade -y

# Install dependencies
apt install -y \
    python3.12 \
    python3.12-venv \
    nginx \
    git \
    curl

# Install uv
curl -LsSf https://astral.sh/uv/install.sh | sh

export PATH="/home/ubuntu/.local/bin:$PATH"

# Clone application
cd /home/ubuntu

if [ ! -d "journal-starter" ]; then
    git clone https://github.com/YOUR_USERNAME/journal-starter.git
fi

cd journal-starter

# Install Python dependencies
/home/ubuntu/.local/bin/uv sync

# Create environment file
cat > .env <<EOF
DATABASE_URL=postgresql://journal_user:YOUR_PASSWORD@DB_PRIVATE_IP:5432/career_journal
OPENAI_API_KEY=YOUR_GROQ_KEY
OPENAI_BASE_URL=https://api.groq.com/openai/v1
OPENAI_MODEL=llama-3.1-8b-instant
EOF

# Create systemd service
cat >/etc/systemd/system/journal-api.service <<EOF
[Unit]
Description=Journal API
After=network.target

[Service]
User=ubuntu
WorkingDirectory=/home/ubuntu/journal-starter
EnvironmentFile=/home/ubuntu/journal-starter/.env
Environment="PATH=/home/ubuntu/.local/bin:/usr/local/bin:/usr/bin"
ExecStart=/home/ubuntu/.local/bin/uv run uvicorn api.main:app --host 0.0.0.0 --port 8000
Restart=always

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable journal-api
systemctl start journal-api


# Configure nginx
cat >/etc/nginx/sites-available/journal-api <<EOF
server {
    listen 80;

    location / {
        proxy_pass http://127.0.0.1:8000;

        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
EOF


ln -sf /etc/nginx/sites-available/journal-api \
       /etc/nginx/sites-enabled/journal-api

rm -f /etc/nginx/sites-enabled/default

nginx -t
systemctl restart nginx

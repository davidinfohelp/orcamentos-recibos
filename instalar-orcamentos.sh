#!/usr/bin/env bash
# Instala o sistema de Orçamentos e Recibos na VPS (Ubuntu 24.04): Docker (app + PostgreSQL), Nginx e HTTPS.
# Uso (como root):  bash instalar-orcamentos.sh
# Pode rodar de novo quantas vezes quiser: ele só atualiza o que já existe (os dados ficam no volume do banco).
set -euo pipefail

# ====== AJUSTE AQUI ======
DOMINIO="orcamentos.concordiainformatica.dev.br"
EMAIL_SSL="david@concordiainformatica.dev.br"
REPO="https://github.com/davidinfohelp/orcamentos-recibos.git"
PASTA="/opt/orcamentos-recibos"
PORTA=8080
# =========================

echo "==> Conferindo a porta $PORTA"
if ss -ltn "sport = :$PORTA" | grep -q LISTEN && ! docker ps --format '{{.Names}}' 2>/dev/null | grep -q orcamentos; then
  echo "!! A porta $PORTA já está em uso por outro programa. Mude PORTA no topo deste script."; exit 1
fi

echo "==> Instalando pacotes do sistema"
apt-get update -y
apt-get install -y curl git nginx certbot python3-certbot-nginx ca-certificates openssl
command -v docker >/dev/null || curl -fsSL https://get.docker.com | sh
if ! docker compose version >/dev/null 2>&1; then
  echo "==> Instalando o docker compose"
  apt-get install -y docker-compose-v2 || apt-get install -y docker-compose-plugin
fi

echo "==> Baixando/atualizando o sistema"
if [ -d "$PASTA/.git" ]; then
  git -C "$PASTA" pull --ff-only
else
  git clone "$REPO" "$PASTA"
fi
cd "$PASTA/orcamentos"

if [ ! -f .env ]; then
  CONVITE="convite-$(openssl rand -hex 3)"
  cat > .env <<EOF
DB_PASSWORD=$(openssl rand -hex 16)
CODIGO_CONVITE=$CONVITE
PORTA=127.0.0.1:$PORTA
JAVA_OPTS=-Xmx384m
EOF
  chmod 600 .env
  echo "==> Criei $PASTA/orcamentos/.env (senha do banco gerada sozinha)."
  echo "    Código de convite para criar contas: $CONVITE  (para trocar: nano $PASTA/orcamentos/.env)"
fi

echo "==> Subindo app + banco (a primeira vez demora alguns minutos)"
docker compose up -d --build

echo "==> Configurando Nginx"
cat > /etc/nginx/sites-available/orcamentos <<EOF
server {
    listen 80;
    server_name $DOMINIO;
    client_max_body_size 5M;
    location / {
        proxy_pass http://127.0.0.1:$PORTA;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF
ln -sf /etc/nginx/sites-available/orcamentos /etc/nginx/sites-enabled/orcamentos
nginx -t && (systemctl reload nginx 2>/dev/null || nginx -s reload)

if ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow 80/tcp && ufw allow 443/tcp
fi

echo "==> Gerando certificado HTTPS"
certbot --nginx -d "$DOMINIO" -m "$EMAIL_SSL" --agree-tos --redirect -n || \
  echo "!! O HTTPS falhou. Confira se o DNS de $DOMINIO já aponta para este IP e rode o script de novo."

echo "==> Esperando o sistema ligar"
for i in $(seq 1 60); do
  if curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORTA/login" | grep -qE '200|302'; then
    echo "Pronto. Abra https://$DOMINIO"; exit 0
  fi
  sleep 5
done
echo "!! Ainda não respondeu. Veja os logs: cd $PASTA/orcamentos && docker compose logs --tail 50 app"

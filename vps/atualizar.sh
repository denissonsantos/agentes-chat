#!/usr/bin/env bash
# Atualiza o agentes.chat desta VPS para a imagem do fork (oficial + melhorias) e volta para a
# anterior sozinho se ele não subir saudável.
#
# Uso (como root, em /opt/agentes):  ./atualizar.sh [imagem]
#   imagem: padrão ghcr.io/denissonsantos/agentes-chat:vps; use uma etiqueta vps-AAAAMMDD-xxxx para fixar
#   uma montagem, ou ghcr.io/agentes-chat/agentes:latest para voltar à imagem oficial.
#
# O docker-compose.override.yml faz o serviço `agentes` usar a etiqueta local agentes-local:atual
# (pull_policy: never). Este script só troca para onde ela aponta, guardando a anterior em
# agentes-local:anterior. Antes de trocar, faz backup do banco em /var/backups/agentes (guarda 7).
set -euo pipefail
cd /opt/agentes

IMAGEM="${1:-ghcr.io/denissonsantos/agentes-chat:vps}"
BACKUPS=/var/backups/agentes
LOG=/var/log/agentes-atualizar.log
ESPERA=300

exec > >(tee -a "$LOG") 2>&1
echo "=== $(date -Is) atualização iniciada: $IMAGEM ==="

cid="$(docker compose ps -q agentes)"
[ -n "$cid" ] || { echo "O contêiner agentes não está rodando."; exit 1; }
anterior="$(docker inspect --format '{{.Image}}' "$cid")"

docker pull --quiet "$IMAGEM"
novo="$(docker image inspect --format '{{.Id}}' "$IMAGEM")"
if [ "$novo" = "$anterior" ]; then
  echo "Já está nesta imagem. Nada a fazer."
  echo "=== $(date -Is) atualização terminou: sem mudança ==="
  exit 0
fi

install -d -m 700 "$BACKUPS"
arq="$BACKUPS/agentes-$(date +%Y%m%d-%H%M%S).sql.gz"
docker compose exec -T postgres pg_dump -U agentes -d agentes | gzip >"$arq"
chmod 600 "$arq"
echo "Backup: $arq ($(du -h "$arq" | cut -f1))"
ls -1t "$BACKUPS"/agentes-*.sql.gz | tail -n +8 | xargs -r rm --

docker tag "$anterior" agentes-local:anterior
docker tag "$IMAGEM" agentes-local:atual
docker compose up -d agentes

saudavel() {
  local fim=$((SECONDS + ESPERA)) c st
  while [ $SECONDS -lt $fim ]; do
    c="$(docker compose ps -q agentes)"
    st="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$c" 2>/dev/null || true)"
    [ "$st" = healthy ] && [ "$(docker inspect --format '{{.Image}}' "$c")" = "$1" ] && return 0
    sleep 10
  done
  return 1
}

if saudavel "$novo"; then
  echo "=== $(date -Is) atualização terminou: success ($(docker image inspect --format '{{index .RepoTags 0}}' "$IMAGEM")) ==="
  exit 0
fi

echo "O agentes não ficou saudável em ${ESPERA}s. Últimas linhas do log:"
docker compose logs --no-color --tail 80 agentes || true
echo "Voltando para a imagem anterior."
docker tag agentes-local:anterior agentes-local:atual
docker compose up -d agentes
if saudavel "$anterior"; then
  echo "=== $(date -Is) atualização terminou: FALHOU, voltou para a anterior ==="
else
  echo "=== $(date -Is) atualização terminou: FALHOU e a anterior também não subiu. Backup: $arq ==="
fi
echo "Uma migração já aplicada não é desfeita pela troca de imagem; se for o caso, restaure o backup acima."
exit 1

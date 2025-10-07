#!/usr/bin/env bash
set -euo pipefail

# Setup Krill (NLnet Labs) - Debian/Ubuntu
# Uso: execute como root
#
# O script:
#  - instala dependências
#  - importa/gera keyring NLnet Labs
#  - adiciona repo NLnet Labs (com arquitetura dinamica)
#  - instala krill, krillup, krillta
#  - faz backup de /etc/krill.conf
#  - ajusta ip = "0.0.0.0" no /etc/krill.conf (idempotente)
#  - habilita e starta o systemd service krill
#  - exibe o token (se existir) com o comando que você solicitou
#
# Altere as variáveis abaixo se quiser.

KRILL_USER="${KRILL_USER:-krill}"
KEYRING="/usr/share/keyrings/nlnetlabs-archive-keyring.gpg"
APT_LIST="/etc/apt/sources.list.d/nlnetlabs.list"
CONF="/etc/krill.conf"
BACKUP_DIR="/root/krill-config-backups"
CODENAME="$(lsb_release -cs || echo bookworm)"

# checa se é root
if [[ $EUID -ne 0 ]]; then
  echo "Execute este script como root (sudo)." >&2
  exit 1
fi

echo "==> 1) apt update + dependências"
apt update -y
apt install -y curl wget gnupg2 apt-transport-https net-tools ca-certificates lsb-release

echo "==> 2) Importando chave NLnet Labs (gpg -> keyring)"
curl -fsSL https://packages.nlnetlabs.nl/aptkey.asc | gpg --dearmor -o "${KEYRING}"
chmod 644 "${KEYRING}"

echo "==> 3) Adicionando repositório (arquivo: ${APT_LIST})"
echo "deb [arch=$(dpkg --print-architecture) signed-by=${KEYRING}] https://packages.nlnetlabs.nl/linux/debian ${CODENAME} main" \
  | tee "${APT_LIST}" >/dev/null

echo "==> 4) apt update (após adicionar repo)"
apt update -y

echo "==> 5) Instalando pacotes: krill krillup krillta"
apt install -y krill krillup krillta

# cria backup do config se existir
mkdir -p "${BACKUP_DIR}"
if [[ -f "${CONF}" ]]; then
  ts="$(date +%Y%m%d-%H%M%S)"
  cp -a "${CONF}" "${BACKUP_DIR}/krill.conf.orig.${ts}"
  echo "==> Backup de ${CONF} salvo em ${BACKUP_DIR}/krill.conf.orig.${ts}"
else
  echo "==> Atenção: ${CONF} não existe ainda. O pacote provavelmente gerou um default após instalação."
fi

# Passo 7: editar /etc/krill.conf para ip = "0.0.0.0"
# Vamos ajustar de forma idempotente: se já tem ip = "0.0.0.0" não altera; se tem outra entrada ip = "..." substitui;
# se não existir, insere no final do arquivo.
echo "==> 7) Ajustando ${CONF}: set ip = \"0.0.0.0\" (idempotente)"

if [[ ! -f "${CONF}" ]]; then
  echo "==> Arquivo ${CONF} não encontrado — criando a partir do default do pacote."
  # cria um arquivo mínimo caso o pacote não tenha criado o conf por algum motivo
  cat > "${CONF}" <<EOF
# krill configuration - minimal
ip = "0.0.0.0"
# ports, database and other settings are using package defaults
EOF
  chmod 640 "${CONF}"
else
  # remove linhas comentadas que sejam exatamente ip = ...? Não removemos comentários
  # se existe uma linha ip = "..." ativa, substitui; senão adiciona no fim.
  if grep -Eq '^\s*ip\s*=\s*".*"' "${CONF}"; then
    # substitui a primeira ocorrência ativa
    sed -i '0,/\(^\s*ip\s*=\s*".*"\)/s//ip = "0.0.0.0"/' "${CONF}"
  else
    # insere no final
    echo -e "\n# added by setup-krill.sh\nip = \"0.0.0.0\"" >> "${CONF}"
  fi
  # garante permissões conservadoras
  chmod 640 "${CONF}"
fi

# Garante propriedade adequada (pacote pode usar usuário específico; mantemos root:root salvo se pacote criar outro)
if id -u "${KRILL_USER}" &>/dev/null; then
  chown "${KRILL_USER}:${KRILL_USER}" "${CONF}" || true
fi

echo "==> 8) Habilitar e iniciar serviço systemd (krill)"
systemctl daemon-reload || true
systemctl enable krill --now
sleep 2
systemctl status --no-pager --full krill || true

# Passo 9: extrair o token com o comando que você especificou
echo
echo "==> 9) Exibindo token encontrado em ${CONF} (com o comando solicitado)"
echo "Comando executado: cat ${CONF} | grep \"token =\" | cut -d'\\\"' -s -f 2"
# usar grep com -s -o? Reproduzimos exatamente o que você mandou (grep "token =" | cut -d'"' -s -f 2)
if grep -q 'token\s*=' "${CONF}"; then
  # mostrar linha e o valor
  token_value=$(cat "${CONF}" | grep "token =" | cut -d'"' -s -f 2 || true)
  if [[ -n "${token_value}" ]]; then
    echo "Token: ${token_value}"
  else
    echo "Não foi possível extrair token — a linha existe mas está vazia."
  fi
else
  echo "Nenhuma linha 'token =' encontrada em ${CONF}."
fi

echo
echo "==> Dicas pós-instalação"
echo "- Se você precisa acessar remotamente, confirme qual porta HTTP/API o Krill está ouvindo no config."
echo "- Ajuste firewall (ufw/nftables/iptables) para liberar o acesso necessário."
echo "- Se quiser que eu gere automaticamente o certificado TLS ou integre um DB externo, me diga."
echo
echo "Script finalizado. Se quiser, eu já gero o playbook/versão Ansible ou a versão para Debian minimal (sem prompts)."

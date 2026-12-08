#!/usr/bin/env bash
# Checagem local, sem credencial e sem rede: bash .github/scripts/publish-targets/test.sh
# Cobre a matriz (resolve-targets.sh), o .npmrc (registry-auth.sh) e o dry-run do publish.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
auth="$here/../../actions/registry-auth/registry-auth.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" npm_config_fetch_retries=0 npm_config_update_notifier=false
mkdir -p "$HOME"

ok() { echo "ok - $*"; }
die() { echo "FALHOU - $*"; exit 1; }
eq() { [ "$1" = "$2" ] || die "$3: esperado '$2', veio '$1'"; ok "$3"; }

# --- matriz ---------------------------------------------------------------
cat > "$tmp/targets.json" <<'EOF'
{ "targets": [
  { "name": "github-packages", "format": "npm", "url": "https://npm.pkg.github.com", "auth": { "type": "github-token" }, "required": true },
  { "name": "cloudsmith", "format": "npm", "url": "https://npm.cloudsmith.io/${CLOUDSMITH_ORG}/${CLOUDSMITH_REPO}/", "auth": { "type": "cloudsmith-oidc" }, "required": false },
  { "name": "nexus", "format": "npm", "url": "https://nexus.example.com/repository/npm/", "auth": { "type": "token-secret", "secret": "NEXUS_TOKEN" }, "required": false },
  { "name": "cloudsmith-maven", "format": "maven", "url": "https://maven.cloudsmith.io/${CLOUDSMITH_ORG}/${CLOUDSMITH_REPO}/", "auth": { "type": "cloudsmith-oidc" }, "required": false }
] }
EOF
m="$(VARS_JSON='{"CLOUDSMITH_ORG":"acme","CLOUDSMITH_REPO":"libs"}' bash "$here/resolve-targets.sh" "$tmp/targets.json")"
eq "$(jq -r 'map(.name) | join(",")' <<<"$m")" "github-packages,cloudsmith,nexus" "só destinos npm entram na matriz"
eq "$(jq -r '.[1].url' <<<"$m")" "https://npm.cloudsmith.io/acme/libs/" "variáveis expandidas na url"
eq "$(jq -c '.[1].unresolved' <<<"$m")" "[]" "nada pendente com as variáveis definidas"
eq "$(jq -r '.[2].auth.secret' <<<"$m")" "NEXUS_TOKEN" "nome do secret preservado"
eq "$(jq -c '[.[].required]' <<<"$m")" "[true,false,false]" "required preservado"

m="$(VARS_JSON='{"CLOUDSMITH_ORG":"acme","CLOUDSMITH_REPO":""}' bash "$here/resolve-targets.sh" "$tmp/targets.json")"
eq "$(jq -c '.[1].unresolved' <<<"$m")" '["CLOUDSMITH_REPO"]' "variável vazia fica pendente só no destino dela"
eq "$(jq -c '.[0].unresolved' <<<"$m")" "[]" "os outros destinos seguem válidos"
eq "$(bash "$here/resolve-targets.sh" "$tmp/targets.json" maven | jq -r '.[0].name')" "cloudsmith-maven" "filtro por formato"

for bad in \
  '{"targets":[]}' \
  '{"targets":[{"name":"a","format":"npm","url":"http://x","auth":{"type":"github-token"},"required":true}]}' \
  '{"targets":[{"name":"a","format":"rpm","url":"https://x","auth":{"type":"github-token"},"required":true}]}' \
  '{"targets":[{"name":"a","format":"npm","url":"https://x","auth":{"type":"senha"},"required":true}]}' \
  '{"targets":[{"name":"a","format":"npm","url":"https://x","auth":{"type":"token-secret"},"required":true}]}' \
  '{"targets":[{"name":"a","format":"npm","url":"https://x","auth":{"type":"github-token"}}]}' \
  '{"targets":[{"name":"a","format":"npm","url":"https://x","auth":{"type":"github-token"},"required":true},{"name":"a","format":"npm","url":"https://y","auth":{"type":"github-token"},"required":true}]}'
do
  echo "$bad" > "$tmp/bad.json"
  if bash "$here/resolve-targets.sh" "$tmp/bad.json" >/dev/null 2>&1; then die "arquivo inválido aceito: $bad"; fi
done
ok "arquivos de destinos inválidos são recusados"

# --- registry-auth ----------------------------------------------------------
export RUNNER_TEMP="$tmp/runner" GITHUB_ENV="$tmp/github_env"; mkdir -p "$RUNNER_TEMP"; unset NPM_CONFIG_USERCONFIG
fake="tok-$RANDOM-$RANDOM"
out="$(MODE=consume AUTH=cloudsmith-oidc REGISTRY_URL=https://npm.cloudsmith.io/acme/libs SCOPE=@acme CLOUDSMITH_API_KEY="$fake" ALWAYS_AUTH=true bash "$auth" write)"
rc="$RUNNER_TEMP/registry-auth.npmrc"
eq "$(sed -n 1p "$rc")" "@acme:registry=https://npm.cloudsmith.io/acme/libs/" "registry do escopo no .npmrc"
eq "$(sed -n 2p "$rc")" "//npm.cloudsmith.io/acme/libs/:_authToken=$fake" "token na chave certa do .npmrc"
eq "$(sed -n 3p "$rc")" "always-auth=true" "always-auth opcional"
eq "$(stat -f %Lp "$rc" 2>/dev/null || stat -c %a "$rc")" "600" ".npmrc com permissão 600"
case "$out" in *"$fake"*) die "o token apareceu na saída" ;; esac; ok "o token não aparece na saída"
eq "$(cat "$GITHUB_ENV")" "NPM_CONFIG_USERCONFIG=$rc" "userconfig exportado para os próximos passos"
if MODE=consume AUTH=github-token REGISTRY_URL=https://npm.pkg.github.com TOKEN_INPUT='' bash "$auth" write >/dev/null 2>&1; then die "token vazio aceito"; fi
if MODE=deploy AUTH=github-token REGISTRY_URL=https://x bash "$auth" validate >/dev/null 2>&1; then die "mode inválido aceito"; fi
if MODE=publish AUTH=cloudsmith-oidc REGISTRY_URL=https://x CLOUDSMITH_ORG_INPUT=acme CLOUDSMITH_SLUG_INPUT='' bash "$auth" validate >/dev/null 2>&1; then die "slug vazio aceito"; fi
if MODE=publish AUTH=github-token REGISTRY_URL='https://npm.cloudsmith.io/${CLOUDSMITH_ORG}/x' bash "$auth" validate >/dev/null 2>&1; then die "url com variável pendente aceita"; fi
MODE=publish AUTH=cloudsmith-oidc REGISTRY_URL=https://x CLOUDSMITH_ORG_INPUT=acme CLOUDSMITH_SLUG_INPUT=ci-publisher bash "$auth" validate
ok "validate recusa mode, slug, token e url inválidos"
rm -f "$rc"
MODE=publish AUTH=token-secret REGISTRY_URL=https://nexus.example.com/repository/npm/ SCOPE='' TOKEN_INPUT="$fake" bash "$auth" write >/dev/null
eq "$(cat "$rc")" "//nexus.example.com/repository/npm/:_authToken=$fake" "token-secret grava só o token quando não há escopo"

# --- publish (dry-run) ------------------------------------------------------
# https://127.0.0.1:9 recusa a conexão: o `npm view` falha rápido e o dry-run não envia nada.
pack() { # pack <dir> <package.json>
  mkdir -p "$tmp/$1" "$tmp/tarballs-$1"; echo "$2" > "$tmp/$1/package.json"
  (cd "$tmp/$1" && npm pack --silent --pack-destination "$tmp/tarballs-$1" >/dev/null)
}
pack free '{"name":"@acme/demo","version":"1.2.3","publishConfig":{"access":"restricted"}}'
pack pinned '{"name":"@acme/demo","version":"1.2.3","publishConfig":{"registry":"https://npm.pkg.github.com"}}'
run() { TARGET_NAME=teste TARGET_URL=https://127.0.0.1:9/alvo DIST_TAG=next DRY_RUN=true TARBALL_DIR="$tmp/tarballs-$1" bash "$here/publish-npm.sh" 2>&1; }

out="$(run free)" || die "dry-run falhou: $out"
case "$out" in *"Publishing to https://127.0.0.1:9/alvo/ with tag next"*) ok "o dry-run aponta para o registry do destino, com a dist-tag" ;; *) die "registry errado no dry-run: $out" ;; esac
case "$out" in *"publicados=1 pulados=0 falhas=0"*) ok "contagem do dry-run" ;; *) die "contagem errada: $out" ;; esac

if out="$(run pinned)"; then die "tarball com publishConfig.registry de outro registry foi aceito"; fi
case "$out" in *"fixa publishConfig.registry"*) ok "tarball preso a outro registry é recusado" ;; *) die "erro inesperado: $out" ;; esac

# Versão que já existe: um `npm` falso responde ao view com a versão e falha se o publish for chamado.
mkdir -p "$tmp/stub"
# shellcheck disable=SC2016 # o $1 é do script gerado
printf '#!/usr/bin/env bash\ncase "$1" in view) echo 1.2.3 ;; *) echo "publish não devia rodar"; exit 1 ;; esac\n' > "$tmp/stub/npm"
chmod +x "$tmp/stub/npm"
out="$(PATH="$tmp/stub:$PATH" run free)" || die "versão existente derrubou o publish: $out"
case "$out" in *"já existe em teste; pulando"*"publicados=0 pulados=1 falhas=0"*) ok "versão que já existe é pulada com aviso, sem publicar" ;; *) die "skip errado: $out" ;; esac

echo "tudo certo"

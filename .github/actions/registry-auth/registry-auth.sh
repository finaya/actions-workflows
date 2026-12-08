#!/usr/bin/env bash
# Usado pela composite action registry-auth. Nunca imprime o token.
#   validate: confere os inputs antes de pedir qualquer credencial.
#   write:    grava o registry do escopo e o _authToken no .npmrc do job.
set -euo pipefail

fail() { echo "::error::registry-auth: $*"; exit 1; }

url="${REGISTRY_URL%/}/"

case "${1:-}" in
  validate)
    case "$MODE" in publish|consume) ;; *) fail "mode inválido: '$MODE' (use publish ou consume)" ;; esac
    case "$url" in https://?*) ;; *) fail "registry-url precisa começar com https://" ;; esac
    case "$url" in *"\${"*) fail "registry-url tem variável sem valor: $url" ;; esac
    case "$AUTH" in
      github-token|token-secret) ;;
      cloudsmith-oidc)
        [ -n "${CLOUDSMITH_ORG_INPUT:-}" ] || fail "cloudsmith-org vazio (variável CLOUDSMITH_ORG não definida?)"
        [ -n "${CLOUDSMITH_SLUG_INPUT:-}" ] || fail "slug do service account vazio para o modo $MODE (variável CLOUDSMITH_SERVICE_SLUG_$(echo "$MODE" | tr '[:lower:]' '[:upper:]') não definida?)"
        ;;
      *) fail "auth inválido: '$AUTH' (use github-token, cloudsmith-oidc ou token-secret)" ;;
    esac
    ;;

  write)
    if [ "$AUTH" = cloudsmith-oidc ]; then token="${CLOUDSMITH_API_KEY:-}"; else token="${TOKEN_INPUT:-}"; fi
    [ -n "$token" ] || fail "sem token para auth=$AUTH"
    case "$token" in *[[:space:]]*) fail "token com espaço ou quebra de linha" ;; esac

    # O arquivo fica no diretório temporário do job (o runner o apaga no fim), nunca no HOME
    # do runner nem no workspace. Se o setup-node já definiu um userconfig, as linhas entram nele.
    file="${NPM_CONFIG_USERCONFIG:-$RUNNER_TEMP/registry-auth.npmrc}"
    umask 077
    {
      [ -z "${SCOPE:-}" ] || printf '%s:registry=%s\n' "$SCOPE" "$url"
      printf '%s:_authToken=%s\n' "${url#https:}" "$token"
      [ "${ALWAYS_AUTH:-false}" != true ] || printf 'always-auth=true\n'
    } >> "$file"
    echo "NPM_CONFIG_USERCONFIG=$file" >> "$GITHUB_ENV"
    echo "registry-auth: $url pronto para ${SCOPE:-(sem escopo)} (modo $MODE, auth $AUTH)"
    ;;

  *) fail "uso: registry-auth.sh validate|write" ;;
esac

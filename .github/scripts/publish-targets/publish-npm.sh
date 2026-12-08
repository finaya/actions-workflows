#!/usr/bin/env bash
# Publica num destino npm todos os .tgz de um diretório, sem rebuild.
# Entrada (env): TARGET_NAME, TARGET_URL, TARBALL_DIR, DIST_TAG, DRY_RUN (true|false).
# Versão que já existe no destino é pulada com aviso. Sai com 1 se algum pacote falhar.
set -uo pipefail

url="${TARGET_URL%/}/"
published=0 skipped=0 failed=0

shopt -s nullglob
tarballs=("${TARBALL_DIR:?}"/*.tgz)
[ "${#tarballs[@]}" -gt 0 ] || { echo "::error::nenhum .tgz em $TARBALL_DIR"; exit 1; }

for tarball in "${tarballs[@]}"; do
  meta="$(tar -xOzf "$tarball" package/package.json)" || { echo "::error::não li o package.json de $tarball"; failed=$((failed + 1)); continue; }
  name="$(jq -r .name <<<"$meta")"
  version="$(jq -r .version <<<"$meta")"

  # publishConfig.registry dentro do tarball ganha da flag --registry: o pacote iria para
  # outro lugar sem avisar. O registry tem de vir só do destino.
  pinned="$(jq -r '.publishConfig.registry // empty' <<<"$meta")"
  if [ -n "$pinned" ] && [ "${pinned%/}/" != "$url" ]; then
    echo "::error::$name@$version fixa publishConfig.registry=$pinned; tire do package.json antes do pack"
    failed=$((failed + 1)); continue
  fi

  # Registry de escopo também ganha de --registry, então vai junto na linha de comando.
  registry_args=(--registry "$url")
  case "$name" in @*/*) registry_args+=("--${name%%/*}:registry=$url") ;; esac

  if found="$(npm view "$name@$version" version "${registry_args[@]}" 2>/dev/null)" && [ "$found" = "$version" ]; then
    echo "::warning::$name@$version já existe em ${TARGET_NAME:-$url}; pulando"
    skipped=$((skipped + 1)); continue
  fi

  publish_args=("$tarball" "${registry_args[@]}" --tag "${DIST_TAG:-latest}")
  [ "${DRY_RUN:-false}" != true ] || publish_args+=(--dry-run)
  if npm publish "${publish_args[@]}"; then
    published=$((published + 1))
  else
    echo "::error::falha ao publicar $name@$version em ${TARGET_NAME:-$url}"
    failed=$((failed + 1))
  fi
done

echo "publicados=$published pulados=$skipped falhas=$failed"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "counts=$published publicados, $skipped já existiam, $failed falhas" >> "$GITHUB_OUTPUT"
fi
[ "$failed" -eq 0 ]

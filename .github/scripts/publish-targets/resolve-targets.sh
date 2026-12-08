#!/usr/bin/env bash
# Lê o arquivo de destinos e imprime a matriz (JSON compacto) dos destinos de um formato.
# Uso: VARS_JSON='{"NOME":"valor"}' resolve-targets.sh <arquivo> [formato]
# ${NOME} na url é trocado pela variável NOME. Variável sem valor não derruba a matriz:
# o destino sai com `unresolved` preenchido e falha sozinho no job dele.
set -euo pipefail

file="${1:?uso: resolve-targets.sh <arquivo> [formato]}"
format="${2:-npm}"
[ -f "$file" ] || { echo "::error::arquivo de destinos não encontrado: $file" >&2; exit 1; }

jq -c --arg format "$format" --argjson vars "${VARS_JSON:-{\}}" '
  def known_formats: ["npm", "maven"];
  def auth_types: ["github-token", "cloudsmith-oidc", "token-secret"];
  def var_re: "\\$\\{(?<n>[A-Za-z_][A-Za-z0-9_]*)\\}";

  (.targets // error("o arquivo precisa de uma lista `targets`")) as $targets
  | if ($targets | type) != "array" or ($targets | length) == 0 then error("`targets` vazio") else . end
  | if ($targets | map(.name) | unique | length) != ($targets | length) then error("`name` repetido ou ausente") else . end
  | [ $targets[]
      | (.name // "") as $name
      | if ($name | test("^[a-z0-9][a-z0-9-]*$") | not) then error("name inválido: \($name)") else . end
      | if (.format as $f | known_formats | index($f)) == null then error("\($name): format desconhecido: \(.format)") else . end
      | if (.url | type) != "string" or (.url | startswith("https://") | not) then error("\($name): url precisa começar com https://") else . end
      | if (.auth.type as $t | auth_types | index($t)) == null then error("\($name): auth.type desconhecido: \(.auth.type)") else . end
      | if .auth.type == "token-secret" and ((.auth.secret // "") | test("^[A-Za-z_][A-Za-z0-9_]*$") | not) then error("\($name): token-secret exige auth.secret com o nome do secret") else . end
      | if (.required | type) != "boolean" then error("\($name): required precisa ser true ou false") else . end
      | select(.format == $format)
      | {
          name: $name,
          format,
          url: (.url | gsub(var_re; ($vars[.n] // "" | if . == "" then null else . end) // "${\(.n)}")),
          auth: { type: .auth.type, secret: (.auth.secret // "") },
          required
        }
      | .unresolved = ([.url | match(var_re; "g") | .captures[0].string] | unique)
    ]
' "$file"

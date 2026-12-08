# Github Actions Reusable Workflows

The idea of this repository is to host reusable github actions workflows

![img](./assets/github_actions_workflows_reusable.jpeg)


## Publicação por lista de destinos (`publish-npm-targets.yml`)

Publica os mesmos `.tgz` em vários registries npm (GitHub Packages, Cloudsmith, Artifactory, Nexus, CodeArtifact...). O repo chamador faz o build e o `npm pack` uma vez, sobe os tarballs como artifact e chama este workflow. Trocar ou acrescentar um registry muda só o arquivo de destinos, nunca o build.

### Arquivo de destinos

`.github/publish-targets.json` no repo chamador:

```json
{
  "targets": [
    { "name": "github-packages", "format": "npm", "url": "https://npm.pkg.github.com", "auth": { "type": "github-token" }, "required": true },
    { "name": "cloudsmith", "format": "npm", "url": "https://npm.cloudsmith.io/${CLOUDSMITH_ORG}/${CLOUDSMITH_REPO}/", "auth": { "type": "cloudsmith-oidc" }, "required": false },
    { "name": "nexus", "format": "npm", "url": "https://nexus.example.com/repository/npm/", "auth": { "type": "token-secret", "secret": "NEXUS_TOKEN" }, "required": false }
  ]
}
```

| Campo | Significado |
| --- | --- |
| `name` | Identificador do destino (minúsculas, números e hífen). Vira o nome do job. |
| `format` | `npm` ou `maven`. Este workflow publica só os destinos `npm`; os `maven` ficam no arquivo para o workflow de Maven, que ainda não existe. |
| `url` | URL do registry, sempre `https://`. `${NOME}` é trocado pela variável `NOME` do repo ou da org (contexto `vars`). |
| `auth.type` | `github-token`, `cloudsmith-oidc` ou `token-secret` (com `auth.secret` = nome do secret). |
| `required` | `true`: a falha derruba o run. `false`: a falha vira aviso e os outros destinos seguem. |

Arquivo malformado derruba o run antes de publicar. Variável sem valor derruba só o destino que a usa.

### Chamada

```yaml
jobs:
  build:
    runs-on: ["self-hosted", "linux", "arm64", "finaya-shared"]
    steps:
      # checkout, setup, build, teste...
      - run: npm pack --pack-destination "$RUNNER_TEMP/release"
      - uses: actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02 # v4.6.2
        with:
          name: tarballs
          path: ${{ runner.temp }}/release/*.tgz
          if-no-files-found: error

  publish:
    needs: build
    permissions:
      contents: read
      packages: write   # github-token
      id-token: write   # cloudsmith-oidc
    uses: finaya/actions-workflows/.github/workflows/publish-npm-targets.yml@<SHA>
    with:
      artifact-name: tarballs
      dist-tag: latest
      workflow-ref: <SHA>   # o mesmo SHA do `uses`
    secrets: inherit        # só se algum destino usar token-secret
```

| Input | Default | Significado |
| --- | --- | --- |
| `artifact-name` | (obrigatório) | Artifact com os `.tgz`. |
| `targets-file` | `.github/publish-targets.json` | Caminho do arquivo de destinos. |
| `dist-tag` | `latest` | dist-tag do npm. |
| `runs-on` | `["self-hosted","linux","arm64","finaya-shared"]` | Runner, string ou JSON array. Precisa de `jq`. |
| `workflow-ref` | (obrigatório) | Ref deste repo de onde saem a action e os scripts. Use o mesmo SHA do `uses`: com um branch aqui, o código que publica muda sem o chamador perceber. |
| `node-version` | `22` | Node usado no publish. |
| `dry-run` | `false` | `npm publish --dry-run`. |

Como se comporta:

- **Um pacote, vários destinos.** Cada job baixa o mesmo artifact. Não há rebuild por destino.
- **Idempotente.** Versão que já existe no destino é pulada com aviso; reexecutar o run publica só o que faltou.
- **Registry vem só do destino.** Tarball com `publishConfig.registry` de outro registry é recusado: tire o campo do `package.json` (pode manter `access`).
- **Resultado.** O job `Resultado da publicação` falha só se um destino `required: true` falhou. O resumo do run mostra uma linha por destino.
- **Reexecução não move dist-tag.** Versão pulada fica com a dist-tag que já tinha. Para mover, use `npm dist-tag add`.
- **O arquivo de destinos é código.** Quem o edita escolhe para qual servidor vai o token e, em `token-secret`, qual secret é usado. Proteja-o com CODEOWNERS no repo chamador.
- **Permissões iguais em todos os destinos.** `permissions` não aceita expressão por destino, então todo job da matriz recebe `packages: write` e `id-token: write`. O token OIDC só é pedido nos destinos `cloudsmith-oidc`.

Variáveis lidas do chamador para `cloudsmith-oidc`: `CLOUDSMITH_ORG` e `CLOUDSMITH_SERVICE_SLUG_PUBLISH`, mais as que a `url` citar (ex.: `CLOUDSMITH_REPO`).

## Autenticação em registry (`registry-auth`)

Composite action em `.github/actions/registry-auth`. Configura o npm (e o Yarn 1) para um registry, num `.npmrc` que vive só no diretório temporário do job.

| `auth` | De onde vem a credencial | Permissão no job |
| --- | --- | --- |
| `github-token` | input `token` (`github.token`) | `packages: read` para consumir, `packages: write` para publicar |
| `cloudsmith-oidc` | OIDC do GitHub trocado por um token curto do Cloudsmith; nenhuma chave guardada | `id-token: write` |
| `token-secret` | input `token` (um secret do repo ou da org) | nenhuma |

`mode` escolhe o service account do Cloudsmith: `publish` usa `cloudsmith-service-slug-publish` (escrita) e `consume` usa `cloudsmith-service-slug-consume` (somente leitura). O workflow de publicação usa `publish`; todo o resto usa `consume`.

Exemplo de `consume` no CI de um app que instala pacotes `@finaya/*` do Cloudsmith:

```yaml
jobs:
  test:
    runs-on: ["self-hosted", "linux", "arm64", "finaya-shared"]
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 # v4.3.1
      - uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020 # v4
        with:
          node-version: '22'
      - uses: finaya/actions-workflows/.github/actions/registry-auth@<SHA>
        with:
          mode: consume
          auth: cloudsmith-oidc
          registry-url: https://npm.cloudsmith.io/${{ vars.CLOUDSMITH_ORG }}/${{ vars.CLOUDSMITH_REPO }}/
          cloudsmith-org: ${{ vars.CLOUDSMITH_ORG }}
          cloudsmith-service-slug-consume: ${{ vars.CLOUDSMITH_SERVICE_SLUG_CONSUME }}
          always-auth: 'true'   # Yarn 1
      - run: yarn install --frozen-lockfile
```

Notas:

- O `.npmrc` do projeto ganha do `.npmrc` do job. Se o repo fixa `@finaya:registry` em outro registry, é esse que vale até a linha ser removida.
- Yarn 2+ não lê `.npmrc`: configure `npmScopes` no `.yarnrc.yml` com o token em `CLOUDSMITH_API_KEY`, que a action deixa no ambiente do job.
- O runner self-hosted precisa de `jq` (exigência da `cloudsmith-cli-action` para exportar o token).

Teste local, sem credencial e sem rede: `bash .github/scripts/publish-targets/test.sh`.

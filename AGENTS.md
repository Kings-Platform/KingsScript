# KingsScript — instruções pra IA

- **Como escrever script** (estrutura, regras, testes): [CONTRIBUTING.md](CONTRIBUTING.md). Seguir sempre.
- **O que é, instalação e lista de comandos:** [README.md](README.md), que é só o resumo. Detalhe de um comando: o `README.md` da pasta dele.
- **Contrato das camadas:** [Scripts/Kings/Layer/README.md](Scripts/Kings/Layer/README.md).
- **Decisões e fases:** `docs/`, local e fora do git — o repo é feito pra poder ser público, e esses docs citam contexto privado. Se a pasta existir, `docs/Roadmap.md` é o ponto de partida.

## O que vale só pra IA

- Docs de decisão em `docs/` são em português; todo o resto do repo é em inglês.
- Testar sempre com `HOME` temporário (ver CONTRIBUTING) — nunca rodar install/uninstall no `HOME` real.
- A IA faz os commits, o push, o PR e o merge; o Gui faz o code review. Merge só depois da aprovação dele — a exceção é o PR que o Self-update mescla sozinho (ver CONTRIBUTING).
- PR sempre aberto como **draft**; vira ready quando tudo está ok. Nenhum workflow roda em draft: virar ready inicia a CI. Nunca mergear com check vermelho ou pendente.
- **Versão:** uma só pro repo. Título do PR `[KTK-1][MINOR] Title` — card opcional; tipo `MAJOR|MINOR|PATCH|NONE`, ou a label `no-version`. No merge em `main`, o workflow `release` cria a tag `x.y.z` **sem prefixo** (tag começa com número) e o GitHub Release, que é o histórico.

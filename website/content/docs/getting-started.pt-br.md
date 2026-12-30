---
title: Primeiros passos
description: O que o Cohors é hoje, o que você precisa e como executá-lo.
---

Cohors é um framework open source para criar jogos de estratégia em tempo real no Godot. Ele tem como
alvo o Godot 4.8 .NET, desktop e consoles, e jogos 2D e 3D.

> **Pré-lançamento.** O Cohors ainda não tem versão publicada. O código em `main` é um protótipo em
> GDScript que está sendo substituído módulo a módulo, sem compatibilidade retroativa, até a primeira
> versão (`0.1.0`). Leia o [Estado do protótipo](./prototype-status.md) antes de depender de algo e
> acompanhe o [Roteiro](./roadmap.md).

## Requisitos

- **Godot 4.8 .NET** (a versão .NET, não a padrão). A camada C# torna a versão .NET obrigatória.
- **.NET 10 SDK** ou mais recente.
- A partir do marco M2, um compilador C++20 e CMake para compilar a extensão nativa (binários prontos
  chegam com a primeira versão).
- Desktop: Windows, Linux ou macOS. Navegador e mobile não são suportados.

## Execute a demonstração

1. Clone o [repositório](https://github.com/rluders/cohors).
2. Abra o `godot/project.godot` no Godot 4.8 .NET.
3. Execute o projeto. Ele abre o lançador de demonstrações, uma lista de
   [demonstrações por recurso](./demos.md) com um botão 2D e um 3D cada. Hoje ele lista o Sandbox; a cena 3D
   dele é a cena do protótipo.

Quer ver o framework em um contexto de RTS jogável? Acesse a **[Cohors Game Demo](https://rluders.github.io/cohors-game-demo/)**.
Ela é uma demonstração de jogo separada, construída sobre o Cohors; o lançador acima continua sendo o
lugar para explorar os recursos individuais do framework.

## Usar no seu próprio projeto

Siga os [tutoriais](./tutorials/index.mdx) (em inglês): [instale o addon](./tutorials/install.mdx), monte uma primeira
cena 2D ou 3D, adicione unidades, selecione e ordene, configure navegação e visão e rode uma economia
pequena. Ainda não há pacote publicado, então copie do repositório apenas a pasta do addon
(`addons/cohors/`); o pacote conterá só essa pasta (sem site, documentação ou ferramentas). Não adicione o
repositório inteiro ao seu projeto. Até a `0.1.0`, qualquer tipo público pode mudar; o
[changelog](/pt-br/changelog) diz o que as versões `0.x` prometem. A [referência de API](./reference/api/index.mdx)
lista cada tipo público.

## Experimente uma versão de desenvolvimento

Cada merge em `main` que altera o addon ou as demonstrações inicia uma compilação que, quando dá
certo, publica uma [versão de desenvolvimento](https://github.com/rluders/cohors/releases/tag/dev): o pacote do addon
`cohors-<versão>-dev.<N>.zip`, as três demonstrações para desktop e o `SHA256SUMS`. Ela substitui a
versão de desenvolvimento anterior, não é testada manualmente, pode quebrar a qualquer momento e não
tem suporte nem garantia de atualização; as demonstrações para desktop não são assinadas. Use-a para
experimentar uma mudança antes de ela ser lançada.

1. Apague `addons/cohors/` do seu projeto Godot 4.8 .NET, se existir.
2. Descompacte o pacote na raiz do projeto, compile o assembly C# uma vez e ative o *Cohors* em
   *Project > Project Settings > Plugins*. O arquivo `addons/cohors/build-info.txt` informa a versão e
   o commit instalados.

Para voltar a uma versão estável, quando houver uma publicada: primeiro baixe o pacote da
[versão mais recente](https://github.com/rluders/cohors/releases/latest), depois apague
`addons/cohors/`, descompacte o pacote na raiz do projeto (não dentro de `addons/cohors/`) e compile o
assembly C# novamente.

## Próximos passos

- [Tutoriais](./tutorials/index.mdx) — monte um protótipo passo a passo, em 2D e 3D.
- [Referência de API](./reference/api/index.mdx) — cada classe, Resource, sinal e evento público.
- [Arquitetura](./architecture/index.mdx) — como o framework é projetado.
- [Demonstrações](./demos.md) — as cenas técnicas e o que cada uma mostra.
- [Cohors Game Demo](https://rluders.github.io/cohors-game-demo/) — uma demonstração jogável de RTS.
- [Roteiro](./roadmap.md) — marcos e estado atual.
- [Estado do protótipo](./prototype-status.md) — o que existe hoje e o que o substitui.

---
title: Primeiros passos
description: O que o Cohors é hoje, o que você precisa e como executá-lo.
---

Cohors é um framework open source para criar jogos de estratégia em tempo real no Godot. Ele tem como
alvo o Godot 4.8 .NET, desktop e consoles, e jogos 2D e 3D.

> **Pré-lançamento.** O Cohors ainda não tem versão publicada. O código em `main` é um protótipo em
> GDScript que está sendo substituído módulo a módulo, sem compatibilidade retroativa, até a primeira
> versão (`0.1.0`). Leia o [Estado do protótipo](./prototype-status) antes de depender de algo e
> acompanhe o [Roteiro](./roadmap).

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
   [demonstrações por recurso](./demos) com um botão 2D e um 3D cada. Hoje ele lista o Sandbox; a cena 3D
   dele é a cena do protótipo.

## Usar no seu próprio projeto

Ainda não. Até a `0.1.0`, qualquer tipo público pode mudar ou desaparecer entre commits, e o plugin do
editor não registra tipos de nó. A primeira versão trará um pacote instalável e um guia de instalação
passo a passo neste site. O pacote contém apenas a pasta do addon (`addons/cohors/`): sem site,
documentação ou ferramentas. Não adicione o repositório inteiro ao seu projeto.

## Próximos passos

- [Arquitetura](./architecture) — como o framework é projetado.
- [Demonstrações](./demos) — as cenas técnicas e o que cada uma mostra.
- [Roteiro](./roadmap) — marcos e estado atual.
- [Estado do protótipo](./prototype-status) — o que existe hoje e o que o substitui.

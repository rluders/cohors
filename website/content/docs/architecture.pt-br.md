---
title: Arquitetura
description: O design que o Cohors está construindo.
---

Esta página descreve o design-alvo. Partes que ainda não existem indicam o marco que as entrega (veja
o [Roteiro](./roadmap)).

## Módulos, não um monólito

O Cohors é um conjunto de módulos opcionais: navegação, movimento, formações, combate, visão,
economia, produção, esquadrões e habilidades. Um jogo ativa apenas o que precisa. Cada módulo declara
entradas (comandos e eventos que consome), saídas (sinais e eventos que emite), dependências e
backends substituíveis, e um registro de módulos valida a combinação no editor (M1).

## Entidades e identidade

Toda entidade — um herói feito de nós ou um de milhares de soldados simulados — tem um `EntityId`
(índice mais geração). Seleção, comandos, visão e minimapa endereçam entidades por ID e consultas
espaciais, nunca varrendo grupos da cena (M1, M4).

- **Entidades em nós** servem para heróis, construções e unidades com comportamento complexo.
- **Entidades simuladas** servem para grandes populações homogêneas; vivem em um `SimulationWorld` com
  tick fixo e são desenhadas a partir de snapshots, por exemplo com MultiMesh (M4).

## Comandos e eventos

A entrada cria um `Command` (tipo, time, IDs destinatários, alvo). Um validador aceita ou rejeita, e
os comandos aceitos são executados a partir de uma fila ordenada (M1). Os módulos se comunicam por
recursos `EventChannel` conectados no inspetor, sem referências diretas entre si. Dados de simulação
de alto volume são enviados em lote; nada emite um sinal por unidade por quadro.

## Navegação, movimento e simulação

- A navegação responde *para onde ir*: uma grade em blocos gerada da colisão ou navmesh do nível, A*
  para caminhos individuais, campos de fluxo para grupos e o navmesh do Godot como backend
  alternativo (M2).
- O movimento responde *como chegar*: steering, separação, desvio e formações (M3).
- A simulação roda a 30 Hz fixos por padrão, separada da renderização (M4).

## 2D e 3D

A simulação trabalha em um plano 2D com altura opcional. Adaptadores espaciais e de apresentação a
ligam a `Node2D` ou `Node3D`, então o mesmo código de jogo funciona em 2D ou 3D. O adaptador espacial
(`SpatialAdapter2D`, `SpatialAdapter3D`) é o primeiro deles: posição e direção são lidas e escritas no
plano da simulação, e um nó 3D mantém a própria altura. Cada recurso tem uma
cena de demonstração 2D e uma 3D.

## Três camadas de linguagem

| Camada | Usada para |
|---|---|
| GDScript | ferramentas do editor, entrada, câmeras, ligação de cenas, demonstrações |
| C# | regras de jogo: dano, alvos, produção, economia, esquadrões, validação de comandos |
| C++ (GDExtension) | os núcleos pesados: consultas de grade, A*/Dijkstra, campos de fluxo, hash espacial, steering e movimento em lote, visão em grade |

As chamadas entre camadas são feitas em lote. Você usa todos os módulos da mesma forma em GDScript ou
C#.

## Escala

O objetivo são cenários experimentais com 5.000–10.000 unidades. É uma meta medida por benchmarks
publicados, não uma garantia; o resultado depende da carga por unidade e do hardware.

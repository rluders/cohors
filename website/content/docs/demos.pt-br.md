---
title: Demonstrações
description: Cenas técnicas que mostram cada módulo em 2D e 3D.
---

As demonstrações são **cenas técnicas de recursos, não um jogo**. Cada uma isola um recurso, existe
como cena 2D e 3D com os mesmos scripts e tem um README com o que observar e os controles. Uma cena
lançadora lista todas.

| Demonstração | Mostra | Marco |
|---|---|---|
| Sandbox | câmera, entrada, adaptador espacial 2D/3D | M0 |
| Seleção | seleção por clique e caixa, ordens por ID | M1 |
| Navegação | geração de grade, custos, caminhos A*, campos de fluxo, sobreposições de depuração | M2 |
| Movimento | steering, chegada, formações | M3 |
| Multidão | 1.000 unidades por um gargalo | M3 |
| Simulação | 5.000 unidades desenhadas a partir de snapshots | M4 |
| Visão | névoa de guerra em grade, revelação, minimapa | M5 |
| Economia | coleta, esgotamento, filas de produção | M6 |
| Combate | esquadrões, ataques, projéteis, habilidades | M6 |

A primeira parte do Sandbox já existe: `godot/demo/sandbox/sandbox_2d.tscn` mostra uma unidade sobre
uma grade, posicionada pelo adaptador espacial 2D, com um `CameraController2D` que se move (setas,
bordas da tela) e aplica zoom (roda do mouse), parando nas bordas do mapa. Clique ou arraste uma caixa
para selecionar, nos dois sandboxes, pelo `SelectionManager` compartilhado; o clique direito emite um
comando em 3D. O projeto abre o lançador (`demo/launcher.tscn`), que lista todas as demonstrações; a cena 3D do Sandbox
ainda é a cena do protótipo descrita em [Estado do protótipo](./prototype-status). Cargas de desempenho ficam em `benchmarks/`, não nas
demonstrações.

A demonstração de Navegação (`demo/navigation/`, entrada "Navigation overlay" no lançador) mostra uma
grade 2D e uma 3D com paredes, uma área com custo, o backend de grade, obstáculos em tempo de execução e
as sobreposições de depuração. O clique esquerdo define o destino do fluxo e o fim do caminho; o clique
direito alterna uma parede, e a sobreposição mostra a mudança de revisão do chunk.

---
title: Roteiro
description: Marcos da fundação até a primeira versão.
---

Os marcos são definidos por entregas, não por datas. O estado atual, a próxima tarefa e os itens
bloqueados ficam na
[sequência de desenvolvimento](https://github.com/rluders/cohors/blob/main/docs/planning/execution/SEQUENCE.md)
e nos [marcos do GitHub](https://github.com/rluders/cohors/milestones).

| Marco | Entrega | Estado |
|---|---|---|
| M0 Fundação | Godot 4.8 .NET fixado, projeto C#, CI, testes, harness de benchmark, sandbox 2D/3D, lançador de demonstrações | Concluído |
| M0.5 Linha de base | Cargas de referência, medições de base, orçamentos de desempenho congelados | Concluído |
| M1 Contratos | IDs de entidade, componentes tipados, canais de eventos, registro de módulos, seleção e comandos por ID | Concluído |
| M2 Navegação | Backends de grade e navmesh, A*, Dijkstra, campos de fluxo, núcleos nativos, sobreposições | Concluído |
| M3 Movimento | Steering, desvio, hash espacial, formações, multidão de 1k | Concluído |
| M4 Simulação | Simulação com tick fixo, snapshots, apresentação MultiMesh, demonstração de 5k | Concluído |
| M5 Visão | Névoa de guerra em grade e minimapa sem nós por unidade | Concluído |
| M6 Jogabilidade | Combate, economia, produção, esquadrões, habilidades | Concluído |
| M7 Lançamento | Ferramentas de editor, painel de depuração, documentação completa, preparação da versão `0.1.0`, relatório 5k/10k | Concluído |
| M8 Jogabilidade, continuação | Tarefas e ordens em fila, coleta, construção, pré-requisitos, linha de visão 3D, linha de tiro, cobertura e terreno | Concluído |
| M9 Composição de entidades | Esquadrões, contenção e guarnições, posse e captura, pontos de controle | Concluído |
| M10 Habilidades e progressão | Atributos e modificadores, runtime de habilidades, efeitos de status, modificadores de equipe, melhorias e desbloqueios | Concluído |
| M11 Controle do mundo | Domínios de movimento, fontes de recursos e reaproveitamento, redes de logística | Concluído |
| M12 Documentação | Referência de API, tutoriais e changelog | Concluído |
| Lacunas da `0.1.0` | Dano tipado, camadas de alvo, dano em área, aquisição de alvos e posturas, ataque em movimento e manter posição, população, pontos de reunião, regras da partida, altura em 3D (#337 a #357) | Concluído |

Fora do plano antes da `0.1.0`: multijogador, navegador e mobile, interface de jogo e um editor de mapas.
A tag `0.1.0` é publicada quando as verificações de lançamento passarem.

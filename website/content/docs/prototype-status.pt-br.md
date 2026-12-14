---
title: Estado do protótipo
description: O que o protótipo atual em GDScript contém e qual marco substitui cada parte.
---

O addon em `main` é um protótipo inicial em GDScript. Ele é **substituído, não migrado**: cada parte
é removida pela tarefa que introduz sua substituta, sem camada de compatibilidade. Esta página é a
única documentação do comportamento do protótipo; não há referência de API para ele.

| Parte do protótipo | Local | Problemas conhecidos | Substituída por |
|---|---|---|---|
| Plugin do editor | `plugin.gd` | não registra tipos | M0-07 |
| Autoload `Raycaster` | `core/raycaster.gd` | só 3D, máscaras de colisão fixas | M0-10 |
| Autoload `Signals` | `core/signals.gd` | vazio | M1-11 |
| `RTSController` | `core/rts_controller.gd`, `demo/common/scripts/rts_controller.gd` | conecta `units_selected`/`command_issued`, que nunca são emitidos; a subclasse da demo não chama `super._ready()` | M1-11 |
| Entidades | `entities/*.gd` | sem identidade estável; componentes buscados pelo nome do nó | M1-03, M1-06 |
| Seleção | `features/selection/` | varre o grupo `units` e projeta cada unidade | M1-08, M4-06 |
| Comandos | `features/command/` | raycast a cada quadro; envio por grupos `team_N_selected` | M1-09 |
| Movimento | `entities/unit_entity.gd`, `MoveState` da demo | um `NavigationAgent3D` por unidade; dois donos do movimento; unidades duplicadas podem não se mover ([#48](https://github.com/rluders/cohors/issues/48)) | M3-02, M3-08 |
| Combate | `features/combat/` | verificação de alcance inválida, erro de digitação `damageable_comonent` faz projéteis não causarem dano, destruição pode ser emitida duas vezes | M6-01, M6-02, M6-03 |
| Recursos | `features/resource/` | — | M6-04 |
| Fila de construção | `features/construction/` | sem duração por item | M6-05 |
| Visão e minimapa | `features/vision/` | dois nós 2D e uma forma 3D por unidade reveladora; um círculo no minimapa por unidade | M5-03, M5-04 |
| Máquina de estados | `features/state_machine/` | sem parâmetros em transições ([#21](https://github.com/rluders/cohors/issues/21)) | decisão pendente antes de M3-08 |
| Câmera | `features/camera/` | só 3D | M1-10 (câmera 2D) |

Bugs do protótipo não são corrigidos no lugar; são encerrados pela tarefa substituta.

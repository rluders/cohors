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
| `RTSController` | `core/rts_controller.gd` | religado no M1-11: segue os canais de seleção e de ordens, sem estado global; o autoload `Signals` e o controlador da demo foram removidos, e a CI rejeita `call_group` e `Signals.` | — |
| Entidades | `entities/*.gd` | identidade (M1-03) e busca tipada de componentes (M1-06) já substituídas; o comportamento ainda é protótipo | M3, M6 |
| Seleção | `features/selection/` | substituída pela seleção por ID (M1-08); consultas espaciais ainda por entidade | M4-06 |
| Comandos | `features/command/` | substituídos pela fila de comandos e pelo validador (M1-09); execução ainda por Node | M4-01, M4-06 |
| Movimento | `entities/unit_entity.gd`, `MoveState` da demo | um `NavigationAgent3D` por unidade; dois donos do movimento; unidades duplicadas podem não se mover ([#48](https://github.com/rluders/cohors/issues/48)) | M3-02, M3-08 |
| Combate | `features/combat/` | verificação de alcance inválida, erro de digitação `damageable_comonent` faz projéteis não causarem dano, destruição pode ser emitida duas vezes | M6-01, M6-02, M6-03 |
| Recursos | `features/resource/` | — | M6-04 |
| Fila de construção | `features/construction/` | sem duração por item | M6-05 |
| Visão e minimapa | `features/vision/` | dois nós 2D e uma forma 3D por unidade reveladora; um círculo no minimapa por unidade | M5-03, M5-04 |
| Máquina de estados | `features/state_machine/` | sem parâmetros em transições ([#21](https://github.com/rluders/cohors/issues/21)) | decisão pendente antes de M3-08 |
| Câmera | `features/camera/` | `CameraController2D` adicionado (M1-10); o rig 3D ainda é protótipo | — |

Bugs do protótipo não são corrigidos no lugar; são encerrados pela tarefa substituta.

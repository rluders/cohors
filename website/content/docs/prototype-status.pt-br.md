---
title: Estado do protótipo
description: Registro do protótipo inicial em GDScript e de qual tarefa substituiu cada parte.
---

Esta página é um registro. As primeiras versões do addon eram um protótipo em GDScript, que foi
**substituído, não migrado**: cada parte foi removida pela tarefa que introduziu sua substituta, sem camada
de compatibilidade. Todas as linhas abaixo foram substituídas; a [referência de API](./reference/api/index.mdx)
documenta o que a `0.1.0` entrega, e as [notas de migração](./reference/migration.mdx) mapeiam os caminhos antigos.

| Parte do protótipo | Local | Problemas conhecidos | Substituída por |
|---|---|---|---|
| Plugin do editor | `plugin.gd` | não registra tipos | M0-07 |
| `RTSController` | `core/rts_controller.gd` | religado no M1-11: segue os canais de seleção e de ordens, sem estado global; o autoload `Signals` e o controlador da demo foram removidos, e a CI rejeita `call_group` e `Signals.` | — |
| Entidades | `entities/*.gd` | identidade (M1-03) e busca tipada de componentes (M1-06) já substituídas; o comportamento ainda é protótipo | M3, M6 |
| Seleção | `features/selection/` | substituída pela seleção por ID (M1-08); consultas espaciais ainda por entidade | M4-06 |
| Comandos | `features/command/` | substituídos pela fila de comandos e pelo validador (M1-09); execução ainda por Node | M4-01, M4-06 |
| Movimento | `entities/unit_entity.gd`, `MoveState` da demo | substituído: um único `MovementSystem` move todas as unidades, sem `NavigationAgent` (M3-02); o `MoveState` da demo apenas inicia, para e observa ordens (M3-08) | — |
| Combate | `features/combat/` | substituído pelos módulos C# de dano, ataque e projétil (M6-01 a M6-03); o host liga os acertos de projéteis ao `DamageableComponent` com `set_damage_sink`, como fazem as demonstrações de combate e de projéteis | — |
| Recursos | `features/resource/` | substituídos pelo módulo de economia (M6-04) | — |
| Fila de construção | `features/construction/` | substituída pelo `ProductionComponent` e pelo módulo de produção (M6-05) | — |
| Visão e minimapa | `features/vision/` | substituídos pelo backend de visão (M5-01 a M5-05); o caminho por unidade e a flag `legacy_vision` foram removidos | — |
| Máquina de estados | `features/state_machine/` | mantida como utilitário leve: dados de transição por `transition_to` e `state_transitioned`, nomes do estado atual e do anterior ([#21](https://github.com/rluders/cohors/issues/21)) | — |
| Câmera | `features/camera/` | `CameraController2D` adicionado (M1-10); o rig 3D ainda é protótipo | — |

Bugs do protótipo não são corrigidos no lugar; são encerrados pela tarefa substituta.

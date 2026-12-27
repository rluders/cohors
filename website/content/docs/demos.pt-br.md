---
title: Demonstrações
description: Cenas técnicas que mostram cada módulo em 2D e 3D.
---

As demonstrações são **cenas técnicas de recursos, não um jogo**. Cada uma isola um recurso, existe
como cena 2D e 3D com os mesmos scripts (as de autoria de mapas, Distribuição em caminho e
Distribuição em área, só em 3D) e tem um README com o que observar e os controles. Uma cena
lançadora lista todas.

| Demonstração | Mostra | Marco |
|---|---|---|
| Sandbox | câmera, entrada, adaptador espacial 2D/3D | M0 |
| Seleção | seleção por clique e caixa, ordens por ID | M1 |
| Navegação | geração de grade, custos, caminhos A*, campos de fluxo, sobreposições de depuração | M2 |
| Movimento | steering, chegada, formações; S deixa todas as unidades mais lentas e R imobiliza uma pelo atributo `movement_speed` (#342) | M3 |
| Multidão | 1.000 unidades por um gargalo | M3 |
| Simulação | 5.000 unidades desenhadas a partir de snapshots | M4 |
| Visão | névoa de guerra em grade, revelação, minimapa | M5 |
| Construtor de base | posicionar um edifício, coletar, enfileirar e produzir uma unidade; uma barra de recursos do HUD com ouro e população, destacada enquanto a população segura a fila (#343, #412); novas unidades saem por uma célula livre e vão ao ponto de reunião (#344); pesquisar um upgrade de armadura na mesma fila, em unidades vivas e nas seguintes (#444) | M6 |
| Combate e esquadrões | dois esquadrões em formação recebem ordens de esquadrão; corpo a corpo, projéteis e uma habilidade com recarga destroem um alvo (M6-08); dano tipado contra classes de armadura (#337), um projétil em arco com dano em área (#341), um escudo de energia no alvo que absorve, quebra e se regenera (#378), unidades vermelhas que escolhem alvos pela postura (#339) e um aviso de VITÓRIA / DERROTA das regras da partida (#345); sobreposição de depuração | M6 |
| Abatido e resgate | uma torre derruba três soldados em vez de destruí-los; um médico resgata dois antes que sangrem até a morte e chega tarde demais para o terceiro, cuja baixa vai para a torre (#455) | M6 |
| Projéteis | projéteis instantâneos, em trajetória e em arco resolvidos pela simulação (M6-03), atingindo um alvo no chão e uma aeronave em altitude em 3D (#353) | M6 |
| Linha de tiro | uma parede bloqueia um tiro até ser destruída (M8-08) | M8 |
| Coleta | coletores coletam e entregam como tarefas, políticas do jogo, cancelar e reatribuir (M8-03) | M8 |
| Esquadrões | dois esquadrões e unidades individuais em um registro de esquadrões: ordens de esquadrão, transferência, despawn, dissolução (M9-01) | M9 |
| Modificadores de equipe | duas equipes com uma doutrina cada: modificador passivo e habilidade estratégica (M10-04) | M10 |
| Construção | prévia e confirmação de posicionamento, trabalho de construtores, cancelamento, o jogo criando o edifício (M8-04) | M8 |
| Distribuição em caminho | mourões de cerca e árvores com semente colocados ao longo de `Path3D`s pelo `PathScatter3D`, assentados no chão (#46) | — |
| Distribuição em área | grama, arbustos e pedras com semente sobre um mapa de 80 × 80 m pelo `AreaScatter3D`, em MultiMeshes por bloco: máscara de ruído, exclusões em volta de uma base e de um campo de recursos, pedras nas células de navegação bloqueadas; um clique coloca um edifício e limpa a cobertura embaixo dele (#379) | — |
| Layouts de formação | slots de `FormationLayout` em linha, grade, cunha e círculo a partir das descrições de prévia (M3-06) | M3 |
| Adaptadores de apresentação | uma unidade de nó ligada a um `EntityId`, conduzida por um snapshot com interpolação explícita (M4-04) | M4 |
| Multidão MultiMesh | 1.000 unidades desenhadas a partir de snapshots por um único `MultiMesh`, sem nós por unidade (M4-05) | M4 |
| Cobertura e terreno | consultas de cobertura direcional com paredes leves e pesadas e tags de terreno; uma política da demonstração transforma os fatos em multiplicador (M8-09) | M8 |
| Posições em cobertura | um esquadrão encontra posições em cobertura atrás de muros baixos, duas buscas por tick, uma célula por unidade; cada unidade verifica de novo a sua célula, e uma ameaça no flanco ou um muro destruído a manda para outra (#452) | — |
| Supressão | uma linha de tiro azul prende no chão um grupo vermelho que avança, com tiros que não ferem e quase acertos; `suppressed` e `pinned` mantêm efeitos de status que primeiro tornam cada unidade mais lenta e depois a param, a unidade em cobertura recebe metade, e um cessar-fogo deixa que se recuperem (#453) | — |
| Pontos de controle | dois esquadrões capturam, disputam e neutralizam três pontos de controle pelo serviço de posse (M11-02) | M9 |
| Domínios de movimento | uma unidade terrestre, uma aquática e uma aérea em seus próprios backends, com uma crista, um lago e uma estrutura; linha de tiro e visão com altura entre elas (M11-01, #346, #351, #352) | M11 |

A primeira parte do Sandbox já existe: `godot/demo/sandbox/sandbox_2d.tscn` mostra uma unidade sobre
uma grade, posicionada pelo adaptador espacial 2D, com um `CameraController2D` que se move (setas,
bordas da tela) e aplica zoom (roda do mouse), parando nas bordas do mapa. Clique ou arraste uma caixa
para selecionar, nos dois sandboxes, pelo `SelectionManager` compartilhado; Ctrl+0–9 salva um grupo de
controle, 0–9 o chama de volta, e um segundo toque rápido centraliza a câmera nele. O clique direito emite um
comando em 3D. O projeto abre o lançador (`demo/launcher.tscn`), que lista todas as demonstrações; a cena 3D do Sandbox
ainda é a cena do protótipo descrita em [Estado do protótipo](./prototype-status.md). Cargas de desempenho ficam em `benchmarks/`, não nas
demonstrações.

A demonstração de Navegação (`demo/navigation/`, entrada "Navigation overlay" no lançador) mostra uma
grade 2D e uma 3D com paredes, uma área com custo, o backend de grade, obstáculos em tempo de execução e
as sobreposições de depuração. O clique esquerdo define o destino do fluxo e o fim do caminho; o clique
direito alterna uma parede, e a sobreposição mostra a mudança de revisão do chunk.

A demonstração de Modificadores de equipe (`demo/teams/`, entrada "Team modifiers" no lançador) dá a duas
equipes uma doutrina como dados da equipe, sem entidade de comandante, pelo `TeamContextBridge`: as unidades
vermelhas recebem velocidade de construção x1,5 e a equipe vermelha tem um bombardeio; as azuis recebem +0,25 e
a azul tem um reconhecimento. O marcador de cada unidade é escalado pela velocidade de construção lida pelo
adaptador de equipe (nada é construído). As duas habilidades passam pelo runtime de habilidades, que controla as
recargas. O clique esquerdo dispara o bombardeio vermelho no ponto e o clique direito o reconhecimento azul;
R revoga ou concede de novo a doutrina vermelha e E elimina a equipe azul. Toda mudança vale no tick seguinte.

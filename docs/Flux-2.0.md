# Flux 2.0: guia do usuário

Este guia descreve o que esta versão do Flux faz, com as frases que ele entende. Quando o comportamento mudar, o guia muda junto. Para memória e preferências, veja [Memória do Flux 2.0](Memoria-2.0.md).

As frases entre aspas são as que o Flux reconhece. Fora delas, o pedido segue para o assistente normal.

## Permissões que você vê

- **Acessibilidade** (Ajustes do Sistema › Privacidade e Segurança › Acessibilidade): necessária para ensinar uma rotina. O Flux não pede essa permissão por conta própria; sem ela, ele diz o que falta e não começa.
- **Pasta Downloads**: o macOS pode pedir acesso na primeira leitura. O texto do pedido diz que o Flux lê só o nome e o tamanho dos arquivos. Ao abrir um arquivo baixado, ele também lê os primeiros 4 bytes para reconhecer atalhos (veja [Segurança dos downloads](#4-segurança-dos-downloads)).
- **Acompanhamento ao vivo**: desligado de fábrica (veja [Acompanhamento ao vivo](#7-acompanhamento-ao-vivo-privacidade)).

## 1. Ensinar uma rotina

Você mostra uma sequência de cliques em botões e itens de menu, e o Flux guarda os nomes desses controles para repetir depois.

**Começar**, com o app que você quer ensinar na frente:

- “vou te ensinar a publicar no blog”, “Eu vou te ensinar uma tarefa”
- “presta atenção que eu vou te ensinar a publicar no blog”, “Flux, presta atenção que eu vou te ensinar uma coisa”
- EN: “I'm going to teach you how to publish”, “Pay attention, I'm going to teach you how to publish”

O comando vale só no início do pedido. Se a frase aparece no meio de uma conversa, não começa ensino.

**Durante:** o Flux fala cada clique que anotou (“Anotei: “Nova aba” em Safari.”).

- **Anota** cliques de mouse em botões, itens de menu, caixas de seleção, botões de opção, links e abas, com o nome do controle e o app.
- **Não anota** o que você digita, senhas, conteúdo da tela, títulos de janela, posições e teclas. Campos de texto e de senha geram só um aviso.
- Controle sem nome não é anotado, porque não dá para achá-lo depois.
- Para sozinho em 10 minutos, e em no máximo 40 passos.
- Para na hora se o app da frente for privado (e-mail, senhas, bancos, conversas, alguns sites como o Gmail) ou um terminal. O que foi anotado é descartado.

**Terminar:** “terminei de ensinar”, “eu terminei de ensinar”, “acabei de ensinar”, “para de aprender”, “fim do ensino”; EN: “I'm done teaching”, “stop teaching”.

O Flux resume os passos e pergunta o nome, se você não tiver dado um. Depois pergunta se pode guardar:

- Guarda com “guarda”, “guardar”, “salva”, “salvar”, “pode guardar”, “sim”, “pode”, “yes” ou “save it”.
- Descarta com “não”, “descarta” ou “no”.

**Durante o ensino também valem:**

- “o que você anotou?” ou “prévia”: lista os passos até agora.
- “cancela o ensino”: descarta tudo, sem guardar.
- “o que dá para ensinar?” ou “what can I teach you?”: resposta local, sem modelo, com o que o ensino faz e não faz.

## 2. Usar uma habilidade ensinada

- “usa a habilidade Abrir aba”, “executa a habilidade Abrir aba”; EN: “run skill Publish”
- “mostra a habilidade Abrir aba”: lista os passos, sem executar.
- “quais habilidades você aprendeu?”: lista os nomes.
- “apaga a habilidade Abrir aba”: apaga a habilidade guardada.

Na repetição, o Flux lê a janela de novo a cada passo:

- O app precisa estar aberto e na frente. Se não estiver, ou se você trocar de app no meio, a rotina para antes do próximo aperto.
- Aperta só um controle com o mesmo papel e o mesmo nome, habilitado. Se não achar nenhum, ou se achar mais de um, para e diz o motivo.
- Se a janela virar privada, se houver um diálogo por cima ou se a janela sumir, para antes de apertar.
- Nomes de ação sensível (enviar, apagar, excluir, publicar, comprar, pagar e similares) pedem confirmação: “pode” aperta, “não” para. Esse “pode” vale só para aquela execução, aquele passo e 60 segundos.
- “para” interrompe no próximo passo. Não desfaz o que já foi apertado.

## 3. Pedidos automáticos

Um pedido automático espera um evento e avisa quando ele acontece. Pode ser pedido em linguagem natural, sem nenhuma palavra especial.

**Sem prefixo**, em português e em inglês:

- “quando o download terminar, me avisa”
- “me avisa quando o download terminar”
- “quando o Safari fechar, me avisa”
- “quando voltar ao Notes, me avisa”
- EN: “when the download finishes, let me know”, “let me know when the download finishes”

**Com a palavra automação:** “automação: quando o download terminar, abre a pasta”.

| Gatilho | Exemplos | Conta como acontecido quando |
|---|---|---|
| Download | “quando o download terminar” | um arquivo novo em Downloads fica completo e com o mesmo tamanho em duas leituras (cerca de 10 segundos) |
| App fechou | “quando o Safari fechar” | o processo que estava aberto deixa de existir |
| App voltou | “quando voltar ao Notes” | o app sai da frente e volta |
| Janela | “quando a janela terminar”, “quando der erro na janela” | a vigia de janela que já existe vê o fim ou o erro |

Depois da vírgula, só cabem estas ações:

- **Avisar:** “me avisa”, “avisa”, “notifica”, “let me know”. Vale para todos os gatilhos.
- **Abrir a pasta Downloads:** “abre a pasta”. Só para download.
- **Abrir um arquivo baixado:** “abre o arquivo”, e só com o nome entre aspas: “quando o download “relatorio” terminar, abre o arquivo”. Sem nome, o pedido é recusado.

Qualquer outra ação, como “clica em Enviar”, é recusada na hora de criar: o Flux não guarda ação livre para depois. Para janela, só avisa.

Regras:

- Até 5 automações pendentes. Prazo padrão de 2 horas, no máximo 24. Ao vencer, nada é feito.
- Cada automação fala no idioma em que foi pedida.
- Ao reiniciar o Flux, as pendentes ficam “interrompidas” e não rodam sozinhas. Para ter uma de novo, peça de novo.
- Listar: “lista automações”. Cancelar: “cancela automação 2”, “cancela automações”.
- Automações de janela não aparecem na lista. Para cancelá-las, diga “para de vigiar”.

## 4. Segurança dos downloads

Antes de abrir um arquivo baixado, o Flux confere de novo: é o mesmo arquivo e o mesmo tamanho da checagem, é um arquivo comum e direto dentro de Downloads, e não é atalho (link simbólico, alias do Finder ou bookmark) nem executável.

- **Abre só** documentos e mídias conhecidos: PDF, texto, RTF, Markdown, CSV, imagens comuns, vídeos e áudios comuns, Word, Excel, PowerPoint, Pages, Numbers, Keynote e EPUB.
- **Nunca abre** apps, pacotes, instaladores, discos de imagem, scripts, HTML, SVG nem documentos com macros.
- Tipo desconhecido: o Flux avisa e não abre.
- Mais de um download terminando ao mesmo tempo: não abre nenhum e diz quantos foram.
- Para reconhecer bookmarks, o Flux lê só os primeiros 4 bytes do arquivo, e só no momento de abrir.

## 5. Sessão: status, pausa, retomada e reset

**Ver:** “status”, “tarefas”, “o que falta”, “o que você está fazendo”, “tasks”.

**Pausar, cancelar e concluir:** “pausa a tarefa”, “pausa a tarefa 2” (o número vem do status); “cancela a tarefa 3”; “conclui a tarefa”.

**Retomar:** “continua”, “continua a tarefa 2”, “continua de onde parou”. A tarefa volta para o assistente, com os passos já feitos marcados como feitos.

**Depois de reiniciar:** tarefas que estavam abertas ficam pausadas. Nada é repetido sozinho. Um “sim” dado antes do reinício não aprova uma ação antiga: confirme de novo.

**Para recomeçar:**

- “nova conversa”: fecha os tópicos abertos, para as pesquisas e descarta o que estava na fila.
- “limpa as tarefas”: apaga o registro de tarefas.
- “cancela tudo”: cancela tarefas, pesquisas e automações.
- “apaga todas as memórias” e “esquece tudo sobre mim”: comandos de memória, que também apagam as automações. Detalhes em [Memória do Flux 2.0](Memoria-2.0.md).
- O botão de fechar da pílula, enquanto o Flux está ocupado: para a fala, as pesquisas, as automações e a gravação, e encerra a conversa.

## 6. Pesquisa em segundo plano

- “pesquisa em segundo plano: qual é a capital da Austrália”. Precisa de uma palavra de segundo plano: “em segundo plano”, “em paralelo” ou “enquanto isso”; EN: “in the background”, “meanwhile”. Sem ela, o pedido segue normal.
- Parar: “para a pesquisa”, “para de pesquisar”, “stop research”.
- Limites: até 2 pesquisas ao mesmo tempo; 3 minutos por pergunta; pergunta de até 400 caracteres; resposta de até 6 000 caracteres.
- Uma resposta que chega depois de parar a pesquisa, ou depois de uma nova conversa, é descartada.
- A pesquisa roda numa sessão separada, só de leitura.

## 7. Acompanhamento ao vivo (privacidade)

Ajuste: **Acompanhar a janela em uso**, na seção “Acompanhamento ao vivo” de Ajustes. Vem **desligado**.

Ligado, o Flux percebe quando você troca de app, e lê a janela e o campo em foco quando age, para não perder o fio. Ele não grava a tela nem tira capturas. O que ele percebe entra só no pedido da vez, e não fica no diário nem na memória. Modelos na nuvem recebem isso só com a opção “Incluir memórias e conversa recente” ligada. Apps privados aparecem só pelo nome.

## 8. Memória e dados guardados

- **Lembrar o que conto sobre mim** (Ajustes › Memória): desligado, o Flux não escreve nada no disco. Automações ficam só na memória, e habilidades ensinadas só nesta sessão.
- **Lembrar tarefas recentes** (Ajustes › Memória): guarda até 20 tarefas por 12 horas.
- Onde ficam: as automações, em `Application Support/Flux/Automations/jobs.json`; as habilidades, em `Ensinadas/` dentro do vault, como arquivos Markdown legíveis.

## 9. Limites e testes

Limites conhecidos:

- O ensino observa só cliques de mouse feitos à mão. Não observa teclado nem texto.
- O replay repete só nomes exatos. Se um botão mudou de nome, a rotina para.
- Não há interface própria para ver o ensino em andamento; o Flux fala o que anota.
- Prazos e limites de automações são fixos, não se mudam por voz.
- Não há ensino em terminal.
- Um passo já apertado não é desfeito.

Testes automatizados do repositório:

- **Cobrem:** frases de ensino e de automação em português e inglês, recusas, normalização de controles, replay contra botões reais de uma janela local, cofre e reinício, downloads com arquivos reais numa pasta temporária, e comandos de sessão.
- **Não cobrem:** a observação ao vivo de cliques (precisa de Acessibilidade e de cliques reais), o monitor global de mouse, o controle real de apps pelo cua-driver, a pasta Downloads do usuário e os pedidos de permissão do macOS.
- Os testes de integração não mostram janela, não usam entrada global e não acessam apps do usuário.
- Este guia não afirma o resultado da suíte completa. Esse resultado é o do build no Xcode.

## 10. Exemplos verificados

Estes exemplos aparecem em testes do projeto:

- Ensino: “Eu vou te ensinar uma tarefa”, “Flux, presta atenção que eu vou te ensinar uma coisa”, “Pay attention, I'm going to teach you how to publish”.
- Ajuda: “o que dá para ensinar?”, “como eu te ensino?”, “what can I teach you?”.
- Automações sem prefixo: “quando o download terminar, me avisa”, “me avisa quando o download terminar”, “let me know when the download finishes”.
- Download com nome: “quando o download “relatorio” terminar, abre o arquivo”.
- Habilidades e automações: “usa a habilidade Abrir aba”, “cancela automação 1”.
- Sessão: “pausa a tarefa 2”, “continua de onde parou”, “nova conversa”, “limpa as tarefas”, “cancela tudo”.
- Pesquisa: “pesquisa em segundo plano: qual é a capital da Austrália”.

# Flux para macOS

[English](README.md) · [Contribuir](CONTRIBUTING.md) · [Licença MIT](LICENSE)

O Flux permite controlar o Mac por voz ou texto, em português e inglês. A pílula mostra o que ele ouviu e está fazendo, e a resposta aparece perto do cursor. Ela acompanha o cursor até ele parar e some depois do tempo de leitura. Arraste o símbolo para escolher onde ela fica. A seta abre a última conversa com o microfone desligado.

<p align="center"><img src="docs/screens/conversation.png" width="840" alt="Janela do Flux com a conversa e os controles de voz em português"></p>

## Instalação a partir do código

Use um Mac com Apple Silicon, macOS 26 ou mais recente, Xcode 27 e a ferramenta Metal. Para usar o modelo do macOS, ative o Apple Intelligence. Alguns recursos visuais exigem macOS 27.

```sh
git clone https://github.com/paulomoguerra/Flux.git
cd Flux
brew install xcodegen
xcodebuild -downloadComponent MetalToolchain
./script/build_and_run.sh
```

O primeiro build baixa dependências e compila o MLX. O projeto usa assinatura local. Para controlar outros aplicativos, instale o [Cua Driver](https://cua.ai/driver) e conceda Acessibilidade e Gravação de Tela ao driver. O Flux precisa da permissão de microfone para ouvir você.

## Primeiros comandos

Segure **Option + Espaço**, fale e solte. Um toque rápido alterna a escuta contínua. **Control + Option + Escape** interrompe a tarefa. Em Ajustes, você pode escolher o atalho, o reconhecedor de voz, o modelo e o dicionário pessoal.

- **T3 Code** — Diga “Escreve assim”. Depois de “Pode ditar”, fale “Ativa as automações”. Confira o texto e diga “Envia”. O Flux verifica se o campo, a conversa e a mensagem continuam iguais antes de acionar a seta. A confirmação do rascunho vale por três minutos. De uma vez só: “Coloca na fila: revisa os testes” ou “Manda ele revisar os testes”. O Flux entrega essas mensagens pelo comando do próprio T3 Code (`t3 thread send`), na conversa que está na tela, e a aparência do botão não importa. Se o agente está parado, ele começa; se está ocupado, a mensagem entra na fila. “Envia” e “Coloca na fila” também valem para o que você mesmo digitou ali.
- **Inglês no meio do português** — “Revisa o pull request”, “Faz o deploy da landing page”. O Cohere Transcribe 2.0, o reconhecedor padrão, acerta sozinho. Com o reconhecedor do macOS, escolha “Português e inglês” em Ajustes › Voz: o Whisper ouve a frase de novo no Mac, e o Codex ou o Claude recebe as duas leituras. Soma cerca de 0,4 s e usa 1,6 GB de memória enquanto está em uso.
- **Manter o fio** (com Codex ou Claude) — “Faz a mesma coisa com a planilha”, “Não, era o contrato”, “O que você acabou de clicar?”. As últimas dez voltas vão junto com o pedido: o que foi dito, o que o Flux fez e o que o impediu. Com o diário ligado, também depois de fechar e abrir o Flux.
- **Ensinar uma rotina** — “Vou te ensinar a publicar no blog”, clique nos botões e diga “Terminei de ensinar”. O Flux anota só os nomes dos botões e menus, nada do que você digita. Para repetir: “Usa a habilidade …”. Ele aperta cada controle só quando há exatamente um com aquele nome e pergunta antes de enviar, apagar, publicar ou pagar.
- **Pedidos automáticos** — “Quando o download terminar, me avisa”. Ele avisa, abre a pasta ou abre o arquivo que você nomeou, e nunca roda outra ação depois.
- **Pesquisa em segundo plano** — “Pesquisa em segundo plano: …”. A pergunta vai para uma sessão separada, só de leitura, e você continua falando.
- **Personalidade** (com Codex ou Claude) — O arquivo `~/FluxVault/Soul.md` diz como o Flux fala: tom, humor, quando discordar. Edite e vale no próximo pedido, ou deixe vazio para desligar. Muda o jeito, nunca as regras. Ele vai junto em cada pedido, então não ponha nada particular. O `Agents.md`, ao lado, diz como ele trabalha: olhar o calendário antes de marcar, terminar a conta, quando perguntar.
- **Threads de código** (com Codex ou Claude) — “Lança uma thread no Codex pra revisar os testes do projeto Padaria”, “Abre duas threads, uma no Claude Code pra corrigir o login e outra no Pi pra escrever o readme”. Cada uma roda separada do Flux, no T3 Code, com qualquer agente ligado lá e com o modelo que você disser. Duas no mesmo projeto ganham uma cópia e uma branch cada. O Flux avisa quando uma termina, falha ou espera você. Depois: “Como tão as threads?”, “O que respondeu a dos testes?”, “Fala pra ela que…”. Para interromper uma thread, use o T3 Code.
- **Clicar sem saber o nome** (com Codex ou Claude) — “Clica nos filtros” acha “Abrir painel de filtros”, e “Baixa o contrato” usa o botão daquela linha. Com três botões iguais, o Flux pergunta qual.
- **Corrigir o que foi escrito** (com Codex ou Claude) — “Não é com Z, é com S”, “Apaga essa palavra e escreve Muse”, “Na verdade é quarta, arruma aí”, “Deixa mais educado”. O Flux lê o que está no campo, muda só isso e mostra como ficou. Nada é enviado até você dizer “Envia”. Se a conversa ou o texto mudou, ele para e avisa.
- **Apps da Apple, opcional** (com Codex ou Claude) — Em Ajustes › Privacidade, ligue o Flux ao [iMCP](https://github.com/mattt/iMCP), um app gratuito que dá acesso a contatos, mensagens, e-mail recebido, fotos, música, clima, mapas, ligações e mais. Vem desligado, e o iMCP só entrega os serviços que você ligar nele.
- **Mouse, janelas e avisos** (com Codex ou Claude) — “Fecha essa janela” aperta o X. “Clica naquele X vermelho” funciona mesmo quando o X é só um desenho: o Flux olha a tela e usa o mouse de verdade. “Passa o mouse por cima de…”, “Copia essa imagem” pelo menu do botão direito e “Fecha essa notificação” também. Para o que tem nome na tela, ele clica sem mexer no seu mouse.
- **WhatsApp** — Diga “Rola a conversa para baixo” e depois “Mais um pouco”. Para corrigir o horário de um rascunho, diga “Não, troca 10 por 11”. Envie em um pedido separado.
- **Navegador** — Pergunte “Sobre o que é essa matéria?” e complemente com “E a Siri?”. Com a memória de tarefas ativa, o Flux confere a página e busca os trechos relevantes por até cinco minutos.
- **Conversa** — Pergunte “O que você acha desse título?” e o Flux olha a janela e dá uma opinião, sem mexer em nada. Comentários como “Boa” ou “Semana que vem eu envio isso” ficam sem resposta e não viram ação.
- **Rolar** — “Rola pra baixo” e “Vai pro fim” funcionam com o mouse sobre um vídeo, um link ou uma aba, e em PDFs. O Flux confere se a página se moveu.
- **Preencher campos** — “Troca Cidade por Natal”, “Apaga o que tá em Nome e escreve Ana”, “Limpa o campo Busca”.
- **Aviso** — Com a janela na frente, diga “Me avisa quando terminar”, “Me avisa quando aparecer Aprovado” ou “Quando terminar, clica em Publicar”. O Flux diz que a janela parou de mudar, mas não sabe se deu certo. “Para de vigiar” cancela.
- **Acrescentar no meio** — Enquanto um modelo trabalha, diga “E coloca a data também” ou “Mas não envia ainda”. Uma mensagem mudada assim fica como rascunho até você dizer “Envia”.
- **Calendário, lembretes, notas, e-mail e páginas** (com Codex ou Claude) — “Marca dentista quinta às 15h”, “O que eu tenho amanhã?”, “Me lembra de comprar pão às 18h”, “Anota aí…”, “Rascunha um e-mail pra ana@example.com”, “O que saiu nesse site?”. O macOS pede sua permissão na primeira vez. Os rascunhos abrem no seu app de e-mail e nunca são enviados.
- **Seus Atalhos** (com Codex ou Claude) — “Deixa a sala pronta pra ver um filme” roda o seu “Modo cinema”. Um atalho que envia, apaga ou compra só roda se você pediu isso.
- **Desfazer a tarefa** — “Desfaz tudo” volta o que a última tarefa mudou, só enquanto continua como o Flux deixou, e diz o que não tem volta.
- **Memória** — Diga “Onde paramos?” para retomar o contexto. “Lembra que prefiro respostas curtas” e “Esquece Jabuti” guardam e apagam notas em Markdown no `~/FluxVault`; nada na memória autoriza uma ação. O histórico de tarefas pode guardar até 20 registros por 12 horas. Você pode apagá-lo em Ajustes.

Os guias do Flux 2.0 trazem todas as frases: [Flux 2.0](docs/Flux-2.0.md) e [Memória](docs/Memoria-2.0.md).

## Privacidade

**O Flux não envia nada aos autores, a menos que você escolha.** Não existe conta, e o envio de dados de uso vem desligado.

- **Dados de uso anônimos, opcionais.** Você pode ligar **Enviar dados de uso anônimos** em Ajustes › Privacidade para ajudar a melhorar o Flux. Ele envia os recursos e os tipos de ação que o Flux usou, a IA escolhida (local, Claude ou Codex), se deu certo, um código de erro, o tempo e as versões do Flux e do macOS. Nunca envia o que você diz ou escreve, nomes de pessoas, nomes dos apps em que o Flux agiu, telas ou arquivos. Um identificador criado a cada abertura agrupa uma sessão e nunca é salvo, então não dá para ligar uma sessão à outra. O [servidor](server) recusa tudo que não tiver o formato de um código, não guarda endereços IP e apaga os dados depois de 90 dias. Ele roda na Vercel e na Neon, que tratam a conexão como qualquer hospedagem. Desligar interrompe na hora e descarta o que estava esperando.
- **No seu Mac.** As informações que você conta e as rotinas que o Flux aprende ficam guardadas por padrão, só neste Mac. Com o diário ligado, as últimas dez voltas também ficam guardadas, para a continuação funcionar depois de reabrir. O diário, a atividade dos apps e o registro técnico vêm desligados. O registro técnico guarda só tipos de evento, contagens, tempos e códigos por 14 dias. Desligar apaga os arquivos.
- **As ferramentas que ele abre.** O Cua Driver envia relatórios de uso aos criadores dele por padrão. O Flux desliga isso com `cua-driver telemetry disable` na primeira conexão, e vale para todos os apps que usam o driver no seu Mac. Se você mesmo ligou os relatórios com `cua-driver telemetry enable`, o Flux respeita a sua escolha. O Claude Code e o Codex também são abertos com a análise de uso desligada.
- **Vigiar uma janela.** Quando você pede um aviso, o Flux lê o texto daquela janela a cada poucos segundos, até acontecer, você dizer “para de vigiar” ou passarem 2 horas. O texto fica na memória do Mac e não vai para nenhum modelo.
- **O que sai do Mac.** Só o que as suas escolhas enviam. Se você escolher Claude Code, Codex ou a Decisions API, esse provedor recebe o pedido e o que precisar da tela, seguindo os termos dele. Um pedido para corrigir um texto que o Flux escreveu leva esse texto junto. Com o iMCP ligado, o que o Flux ler ali para responder também vai para esse provedor. Compartilhar memórias e conversas anteriores é um ajuste separado, desligado por padrão. Com ele ligado, cada pedido leva também as últimas dez voltas, o texto que está no campo da mensagem e, nas ordens, até 40 linhas da janela da frente (os nomes e textos que o Flux lê nela), para o modelo escolher e apertar numa resposta só. Conversas, e-mail, bancos, senhas e assistentes vão só com o nome do app. **Acompanhar a janela em uso**, em Ajustes, também vem desligado. As buscas que você pede abrem no navegador. Os modelos de voz locais são baixados do Hugging Face no primeiro uso.

## Controle

Teste primeiro em uma janela de treino. Um pedido explícito pode enviar uma mensagem, alterar arquivos ou iniciar trabalho em outro aplicativo. O filtro de voz pode se enganar. Comece pelo atalho de fala e confira as permissões antes de usar a escuta contínua.

O reconhecimento de voz roda no Mac: Cohere Transcribe 2.0 por padrão (baixa 2,4 GB na primeira vez), Cohere Nano, o do sistema, Parakeet ou Whisper. O ditado opcional do Claude Code envia áudio à Anthropic. Para respostas em voz alta em português, instale `espeak-ng`.

Escolha o modelo do macOS ou Ollama para processamento local. Para usar Claude Code ou Codex, entre na conta pelo respectivo CLI. Um modelo na nuvem pode receber o pedido, controles da janela, trechos de páginas e capturas de tela. A Decisions API é opcional e tem cobrança separada.

Se você ligar o diário, ele guarda falas e respostas. Evite colocar diários, chaves ou dados de terceiros em relatos de erro. Consulte o [guia de contribuição](CONTRIBUTING.md) para testar com exemplos fictícios.

## Autoria

Criado por [Paulo Mateus](https://github.com/paulomoguerra) e colaboradores do Flux. Você pode usar, modificar e comercializar o código seguindo a [licença MIT](LICENSE). Preserve o aviso de autoria e a licença ao redistribuir cópias ou partes substanciais do código. Fontes, ícone, modelos e ferramentas externas seguem seus próprios termos. Veja os [créditos](docs/CREDITS.md).

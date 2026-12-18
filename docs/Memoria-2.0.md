# Memória do Flux 2.0

O Flux guarda o que você pede em arquivos de texto no seu vault. A memória só diz o que você gosta e o que já aconteceu: nada dela autoriza o Flux a agir.

## Os quatro tipos de nota

| Tipo | Como criar | Onde fica |
|---|---|---|
| Fato sobre você | "lembra que minha cor favorita é azul" | `Me.md` |
| Preferência | "lembra que prefiro respostas curtas" | `Preferences.md` |
| Lição | "aprende que resumo em tópicos" | `Learnings.md` |
| Nota de projeto | "lembra que no projeto Jabuti, o deploy só depois do CI verde" | `Projects/Jabuti.md` |

`Memory.md` é a página que mostra a contagem e as últimas mudanças. As rotinas aprendidas ficam em `Skills/Learned/`.

Em inglês funciona igual: "remember that…", "learn that…", "for project Jabuti, …".

## Comandos

- **Guardar:** "lembra que…", "guarda que…", "anota que…", "remember that…". Uma preferência é reconhecida pelo começo da frase: "prefiro", "gosto", "não gosto", "quero que você".
- **Projeto:** "lembra que no projeto Jabuti, …". "aprende que no projeto Jabuti, …" também vira nota do projeto, não lição.
- **Ensinar uma lição:** "aprende que…" ou "learn that…", sem nome de projeto.
- **Corrigir uma resposta:** "não era isso, o certo é abrir o Safari". O Flux guarda a correção como lição do app em foco. Precisa ter a reclamação e o "o certo é".
- **Esquecer um assunto:** "esquece <assunto>". Remove as linhas com essas palavras em todos os arquivos, de vez. As frases que citavam essas linhas no `Memory.md` também saem.
- **Esquecer tudo:** "esquece tudo sobre mim" ou "apaga todas as minhas memórias". Apaga as linhas de fatos, preferências, lições e projetos, e as tarefas recentes. O diário, as rotinas e `Soul.md`/`Agents.md` ficam.
- **Ver:** "o que você sabe sobre mim" ou "o que você aprendeu" (até 8 itens).

Não funciona por voz:
- "esquece tudo" sem "sobre mim" não apaga nada.
- "esquece isso" não é reconhecido. "apaga isso que você guardou" só funciona se o modelo entender o pedido. Use o assunto.
- "no projeto X, …" sem o "lembra que" ou o "aprende que" na frente não é pedido de memória.

## Ver e corrigir

- **Ajustes › Memória:** a lista de fatos, preferências e notas de projeto aparece abaixo de "Lembrar o que conto sobre mim", com ✕ para esquecer cada um. Lições não aparecem lá. "Mostrar no Finder" abre o `Me.md`.
- **Arquivos:** abra o vault no Obsidian ou num editor. `Memory.md` mostra o que está em uso, o que não é usado por segurança e as últimas mudanças, sem o texto das notas.
- **Corrigir:** edite a linha no arquivo. O Flux lê de novo no próximo pedido. Você pode tirar o comentário do fim da linha, que guarda data e origem, sem perder o texto.
- **Substituir:** diga de novo, com "lembra que…", a versão nova. Se as duas frases começarem pela mesma palavra e tiverem pelo menos duas palavras principais em comum, a antiga vira `substituída`: o texto fica no arquivo, mas deixa de ser usado. Isso vale só para linhas que o próprio Flux escreveu.
- **Rotina errada:** logo depois de uma rotina salva, a frase inteira "não funcionou", "não deu certo", "deu errado", "está errado", "não era isso" ou "você errou" tira essa rotina.

## Linhas que você escreveu à mão

Uma linha sem o comentário do Flux, ou com uma palavra que o Flux não conhece no comentário, é sua. Ela tem prioridade:

- O Flux nunca a substitui nem a arquiva.
- Se uma frase nova a contradiz, a frase nova é guardada numa linha de conflito (`state=conflict`), sem uso. A sua linha fica como está. Ajustes › Memória mostra o aviso, sem repetir o texto das suas linhas.
- Para usar a frase nova, apague o `state=conflict` dela. Então as duas linhas passam a valer, e você decide qual manter.

## Avisos de gravação

Quando o Flux não consegue gravar, ele diz e não finge ter feito:

- "Could not save…" (ao lembrar): nada foi escrito.
- "Could not forget…" (ao esquecer): nada foi apagado no arquivo que falhou. Os outros arquivos podem ter mudado, e o aviso diz quais.
- Ajustes › Memória mostra o último aviso em vermelho, com o nome do arquivo, nunca o texto das notas.

Os motivos são estes: o arquivo é um atalho para outro lugar; o arquivo mudou enquanto o Flux trabalhava nele; ou o disco não aceitou a escrita.

## O que sai do Mac

- **Modelos locais** (Ollama e o modelo do sistema): recebem a memória que se aplica ao pedido. Nada sai do Mac por esse caminho.
- **Claude Code e Codex:** recebem a memória só com **"Incluir memórias e conversa recente"** ligado. Sem ela, recebem só `Soul.md`, `Agents.md` e o contexto de sempre.
- **API de decisões (nuvem):** recebe o texto do pedido e os rótulos das opções. Não recebe as notas.
- **Desligar:** "Lembrar o que conto sobre mim" desliga fatos, preferências, lições e projetos. "Aprender com tarefas concluídas" desliga lições e rotinas. "Manter um diário de conversas" controla o diário; "Lembrar tarefas recentes" controla o histórico de tarefas.

## Limites

- Uma nota tem de 8 a 200 caracteres e pelo menos duas palavras. Pergunta não vira nota.
- Até 300 linhas em uso por arquivo. Passou disso, a mais antiga que o Flux escreveu é `arquivada`: continua no arquivo, sem uso. As suas linhas nunca são arquivadas.
- Por pedido: no máximo 6 notas e cerca de 900 caracteres.
- Lição com negação ("não", "nunca", "not") não é guardada: é ambígua.
- Rotina só é repetida depois de dar certo duas vezes, ou se você ensinou, ou se deu certo depois de uma falha.
- Não são guardados: senha, chave ou código de verificação; e-mail, CPF, telefone ou conta; endereço de página; frases que pareçam instrução de tela.
- Com janela privada em foco (mail, chat, banco, senhas), o Flux não aprende nem guarda por conta própria. Um "lembra que…" que você diz de propósito é guardado.
- A comparação por significado só roda com o modelo de frases da Apple e até 120 notas. Sem ele, vale só a comparação de palavras.

## Projetos

Um projeto é um arquivo em `Projects/`, com duas linhas no começo:

- `Apps:` os apps do projeto.
- `Termos:` as palavras que o nomeiam. Por padrão, o nome em minúsculas.

As notas de um projeto entram num pedido quando um dos apps está na frente, ou quando todas as palavras de um termo aparecem na janela ou no pedido ("Flux" não conta), ou quando o pedido tem palavras em comum com a nota.

O nome tem de 1 a 40 caracteres (letras, números, espaço, hífen, underscore). Barra, ponto ou caminho são recusados. Arquivo ligado (link) é ignorado e nunca escrito.

## Arquivos que você já tem

- Ao abrir o Flux, nenhum arquivo seu é reescrito. Só os que faltam são criados.
- Na primeira mudança, o Flux acrescenta a contagem e a lista de mudanças em `Memory.md`. O resto continua como você escreveu.
- Se você editar um arquivo enquanto o Flux o muda, ele não grava por cima: o aviso aparece em Ajustes.

## Zerar o que aprendi

Em Ajustes › Memória, "Zerar o que aprendi…" pede confirmação. Depois, preferências, lições e notas de projeto vão para uma pasta nova dentro de `Archive/`, com a data no nome. Você pode ler essas pastas ou copiar o que quiser de volta à mão.

- `Archive/` guarda só o que foi zerado: `Preferences.md`, `Learnings.md` e a pasta `Projects/`.
- `Me.md`, `Soul.md`, `Agents.md`, o diário e as rotinas aprendidas não entram nela e não mudam.
- Nada é apagado. Se um arquivo não puder ser movido, o aviso diz o que faltou e o que já foi movido.

Ainda não há comando de voz para zerar.

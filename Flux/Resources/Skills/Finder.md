# Finder

The menus of the Finder ("Nova Pasta", "Duplicar", "Comprimir", "Obter Informações"…) already work by name.

### criar uma pasta (nova)
- menu Arquivo|File > Nova Pasta|New Folder

### criar uma pasta (nova) (chamada) (nome) {texto}
- menu Arquivo|File > Nova Pasta|New Folder
- wait 0.8
- type_text "{texto}"
- press_keys return

### abrir os arquivos escondidos
- also: abrir os arquivos ocultos | esconder os arquivos ocultos
- press_keys cmd+shift+.

### abrir em lista
- also: modo lista | abrir como lista | mudar (para) lista
- menu Visualizar|View > como Lista|as List

### abrir em ícones
- also: modo ícones | abrir como ícones | mudar (para) ícones
- menu Visualizar|View > como Ícones|as Icons

### abrir em colunas
- also: modo colunas | abrir como colunas | mudar (para) colunas
- menu Visualizar|View > como Colunas|as Columns

### apagar o arquivo (selecionado)
- also: apagar os arquivos (selecionados) | mandar (isso) (para) o lixo | jogar no lixo | jogar fora | mandar (para) a lixeira | mover (para) o lixo | apagar
- menu Arquivo|File > Mover para o Lixo|Move to Trash

### copiar o caminho (do) (arquivo)
- menu Editar|Edit > Copiar como Nome do Caminho|Copy as Pathname

### renomear (o) (arquivo) (a) (pasta) {texto}
- menu Arquivo|File > Renomear|Rename
- wait 0.4
- press_keys cmd+a
- type_text "{texto}"
- press_keys return

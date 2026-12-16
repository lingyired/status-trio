# Versão %VERSION% (Build %BUILD%)

## Novidades e melhorias

### Várias instâncias de ícone

- Adicione várias instâncias de ícone: cada ícone pode definir seus próprios arcos, ícone central, exibição inferior e interação de clique.
- Novas formas de anel “quadrado reto” e “quadrado arredondado”.

### Barra de menus e aparência dos ícones

- A frequência de CPU agora está disponível no ícone central: mostra a frequência do chip ponderada pela contagem de núcleos P/E/S; se a leitura estiver ausente ou desatualizada, mantém a última estimativa em vez de piscar `--`.
- O ícone central da fonte de entrada pode exibir maiúsculas/minúsculas do inglês: seguir Caps Lock / Shift, sempre A ou sempre a; configurável por ícone, e instâncias antigas herdam do ícone principal.
- Na barra de menus, o elemento “Bateria” com a cor “Seguir fonte de dados” agora reutiliza a cor de status do anel de bateria.
- Na primeira instalação e primeira execução, o ícone principal aparece por padrão à direita da barra de menus (a cerca de 200 pt da borda direita).

### Instâncias da barra de menus

- Cada elemento da barra de menus pode substituir o tamanho da fonte, negrito e dígitos monoespaçados; quando não definido, segue o estilo da linha atual.
- As ações de detalhe podem abrir “Somente detalhe” ou “Resumo + detalhe” lado a lado, salvo por instância.

### Ações rápidas

- Nova opção “Limpar teclado”: bloqueia a entrada normal do teclado enquanto o mouse e o trackpad continuam funcionando; pressione ⌃⌥⇧⌘+Return para sair. Requer permissão de Acessibilidade.

### Ajustes e busca

- Nova página “Cores” para gerenciar todas as cores de ícones e painéis em um só lugar; “Primária” segue a aparência do sistema e cores fixas mantêm a transparência.
- Busca na barra lateral de Ajustes: digite uma palavra-chave para ver resultados e clique para ir ao ajuste correspondente; buscas com várias palavras e nomes de métricas também funcionam.
- A janela de Ajustes agora tem largura mínima de 1000 pt e pode ser reduzida até 900 pt.
- “Ajustes do app → Janela → Restaurar tamanho da janela de ajustes” está disponível em builds de lançamento e pode ser encontrado pela busca.
- Melhorias nas traduções para chinês tradicional.

### Painel

- As áreas clicáveis agora compartilham um destaque ao passar o mouse; painéis de vidro usam o Liquid Glass nativo.
- Corrigida a medição da altura das linhas do AirPods, além do espaço reservado e da descoberta do modo de escuta Bluetooth.
- Na aparência “Automática”, alternar o modo escuro não desativa mais a programação automática do sistema; “Manter automática” vem desativado por padrão e acompanha mudanças de tema externas.

### Hardware e memória

- “Memória usada” agora corresponde ao Monitor de Atividade; nova opção “Incluir memória limpável na memória usada” (desativada por padrão).
- A pressão de memória agora é amostrada para o anel de RAM e a página de memória, mantendo o último valor durante leituras lentas.
- Os limites padrão de temperatura da CPU agora são: aviso 75 °C e crítico 90 °C.
- Os cartões de anel de hardware seguem a unidade de exibição escolhida; monitores DDC externos indisponíveis não são mais sondados repetidamente, e cada tela pode tentar novamente o brilho separadamente.

### Repouso e ativação

- A proteção contra suspensão com a tampa fechada agora relê e restaura o estado após um reset externo, e gravações de estado são confirmadas por leitura independente.
- Corrigido o problema de a bateria ou a barra de menus não atualizar após uma noite com a tampa fechada.

### Desempenho

- Reduzido o custo de amostragem de disco, reconstrução da barra de menus e gravação de ajustes; a amostragem de hardware é retomada após a tela acordar.
- Limitada a concorrência de leituras de bateria após tempos limite, para que leituras antigas não sobrescrevam a atual.

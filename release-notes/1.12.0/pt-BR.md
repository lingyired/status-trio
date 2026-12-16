# Versão %VERSION% (Build %BUILD%)

## Novidades e melhorias

### Painel e barra de menus

- Escolha a animação de abertura do painel de status em Ajustes: Fade (padrão), Queda, Deslizar, Rápida ou Nenhuma.
- A largura de uma instância da barra de menus agora é um mínimo real: leituras mais longas alargam o item em vez de serem cortadas, e velocidades de rede abaixo de 1 KB/s aparecem como B/s.
- As Ações rápidas podem mostrar 2–5 blocos por linha, com uma altura de bloco separada (Compacta, Padrão, Ampla); uma lista curta se estende por toda a linha.
- As Ações rápidas incluem uma sobreposição de limpeza que cobre a tela atual e mostra o atalho de saída.
- A classificação de memória agora mostra a pegada física de memória e o RSS lado a lado.
- A temperatura da bateria pode usar a unidade °C completa nos anéis da barra de menus e do Dock (Ajustes › Monitoramento de hardware).
- Nova opção: a roda do mouse ajusta os controles de volume, brilho e entrada; se desativada, a roda rola o painel.
- A página de detalhes anexada mantém a altura entre aberturas, aparece junto com o resumo e o painel continua rolável enquanto a altura se estabiliza.
- As linhas de fones de outros fabricantes não mantêm mais um espaço vazio do modo de audição quando uma leitura termina sem controle.
- A lista de instâncias da barra de menus continua acessível em janelas estreitas, e as unidades de velocidade agora mostram exemplos.

### Bateria e carregamento

- “Carregar até 100% agora” tem seu próprio interruptor de cancelamento, desativado por padrão; ativá-lo pede confirmação. Cancelar grava o limite de carga configurado em Ajustes.
- O resumo do painel e a página de detalhes da bateria agora compartilham o mesmo botão de carga.
- O modo de alto desempenho agora segue a chave de gravação unificada `powermode` quando o `pmset -g` a informa (macOS 15.8 e firmware posterior).

### Limite de carga no macOS 13–15 (beta)

- Um novo limite de carga experimental mantém um teto de 80–100% pelo assistente de energia: `BCLM` no Intel, `CH0B`/`CH0C`/`CHTE` no Apple Silicon, ou a faixa de firmware `bfD0`/`bfE0`/`bfF0` no macOS 15.7 e posterior.
- Escolha se fechar a tampa pausa o carregamento ou mantém o Mac acordado até o teto.
- “Carregar até 100% agora” termina em 100% e restaura o teto.
- Após uma atualização do macOS, o limite é desativado automaticamente; ative-o novamente se ainda quiser.
- É um beta: o comportamento em hardware real ainda está sendo validado. Desative o Carregamento Otimizado da Bateria do macOS para não competir com o limite e use a ação de restauração em Ajustes se uma gravação for interrompida.

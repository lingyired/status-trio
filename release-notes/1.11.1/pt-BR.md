Esta versão é dedicada à minha esposa tão esperta. Vamos nos casar — obrigado pela sua paciência e companhia. As próximas versões, quero atualizar com você.

# Versão %VERSION% (Build %BUILD%)

## Novidades e melhorias

### Layout da barra de menus

- A barra de menus agora pode ter várias instâncias independentes, cada uma com seu próprio item de status; predefinições integradas cobrem rede, CPU, GPU, memória, disco, consumo e ventoinha, e continuam editáveis depois de adicionadas.
- Cada instância aceita duas linhas, misturando fontes de dados, texto e ícones em linha, com fonte, tamanho, cor e alinhamento definidos por linha; os valores mudam sem tremer.
- Exporte todas as instâncias ou importe em lote; cada instância pode definir separadamente a ação de clique e de passar o mouse, e ser desativada sozinha pelo menu de contexto.

### Frequência de coleta

- Uma nova página «Frequência de coleta» gerencia num só lugar a cadência do painel, da barra de menus, do Dock e do histórico em segundo plano, com um controle deslizante por coletor.
- Três predefinições — Economia, Equilibrado, Responsivo — aplicam tudo de uma vez; a atualização da interface pode ser limitada separadamente, e coletores sem uso pausam automaticamente.

### Ações rápidas

- As pílulas de manter ativo viram uma grade de ações rápidas reordenável, com manter o sistema acordado, modo escuro, Night Shift, bloquear tela e proteção de tela.
- A grade pode mostrar 4 ou 5 por linha; com «Evitar repouso ao fechar a tampa» e apenas a tela integrada, fechar a tampa desliga a tela, e isso pode ser desativado nos ajustes.

### Aparência

- Novo Ajustes › Painel de status › Aparência: seguir o sistema, claro ou escuro. Afeta apenas as janelas do Status Trio e vale na hora.

### Guia e ajustes

- O guia de primeira configuração ganha uma página para marcar seções do painel de status e predefinições da barra de menus.
- A barra lateral de ajustes agora tem três grupos recolhíveis com as páginas reorganizadas; Painel de status e Ajustes do app ficam fixos na parte de baixo; novos estilos de unidade de velocidade (padrão/compacto/mínimo) valem para o painel e a barra de menus.

### Frequência da CPU

- A frequência estimada agora cobre M1–M6, corrige `0.00 GHz` no M4/M5 e adiciona detecção multicluster e exibição de supernúcleos para M5 Pro/Max e M6.

## Correções

- Os níveis das baterias Bluetooth aparecem na hora pelo cache ao abrir o painel, não piscam mais ao reabrir e mantêm a ordem das linhas após releituras e ao ligar/desligar o rádio.
- Corrigida a gravação de áudio espacial dos AirPods, que era ignorada.
- Uma linha de escuta recolhida ocupa no máximo uma linha, e a altura do painel não pula mais.
- A lista de apps mais pesados no cartão de rede segue a cadência configurada em vez de 5 segundos fixos.
- Corrigida a largura das colunas dos cartões em 940 pt, o rodapé fixo das páginas de painel e app, e a exibição dos blocos coloridos.
- Painéis ocultos liberam o conteúdo, o CPU ocioso das instâncias da barra de menus diminui, a renderização só redesenha quando os valores mudam e a escuta de volume é por eventos.

# Versão %VERSION% (Build %BUILD%)

## Otimizações

### Barra de menus

- A renderização dos grupos da barra de menus foi otimizada: ícones, bitmaps de texto e quadros da animação de carregamento inalterados agora são armazenados em cache para evitar redesenhos repetidos. Isso reduz o uso de CPU e o consumo de energia em repouso, com uma melhoria mais perceptível durante o carregamento.

## Correções

### Monitoramento

- Corrigida a classificação de memória que omitia processos de root e de outros usuários: quando a pegada física de memória não pode ser lida, a classificação agora usa a memória residente (RSS) que o sistema continua informando, então processos como as máquinas virtuais Parallels não somem mais da lista.

🎄 Feliz Natal a todos!

# Versão %VERSION% (Build %BUILD%)

## Novidades e melhorias

### Grupos da barra de menus

- Novos grupos na barra de menus: combine ícones e texto em um único grupo e controle livremente o espaçamento interno — ideal para quem quer uma barra de menus mais compacta.
- Vários grupos são suportados, e qualquer ícone e texto podem ser combinados livremente.

### Posição de exibição

- A antiga posição de exibição de quatro opções agora são três interruptores independentes: “Mostrar ícone no Dock”, “Mostrar ícones na barra de menus” (inclui o ícone principal e as instâncias de ícone) e “Mostrar instâncias de texto na barra de menus”. A entrada de ajustes passa a se chamar “Posição de exibição e Dock”.

### Texto e ícones da barra de menus

- A página “Layout da barra de menus” passa a se chamar “Layout do texto da barra de menus”. As instâncias de texto agora são desenhadas diretamente em uma visualização: o texto se alinha aos pixels do dispositivo, fica mais nítido e acompanha imediatamente a aparência clara/escura do sistema.
- As instâncias de texto ganham o ajuste “Espaçamento entre linhas” (0–8 pt), salvo com cada instância.
- O anel externo dividido dos AirPods agora se alinha ao anel de bateria fechado: corrigidos a largura da abertura superior e a posição vertical nos anéis quadrados (#457).

### Ações rápidas

- “Limpar teclado” agora também bloqueia as teclas de função F1–F12; energia, repouso, reiniciar e desligar continuam funcionando.
- Nova opção “Bloquear também o trackpad e o mouse” (desativada por padrão): cliques, arrastos e rolagem são ignorados durante a limpeza para evitar toques acidentais.
- A saída da limpeza agora é segurando Esc por 3 segundos (soltar ou pressionar outra tecla cancela) em vez de ⌃⌥⇧⌘+Return; a dica de saída continua visível durante a limpeza.

### Ajustes

- “Abrir ao iniciar sessão” agora fica sincronizado com o sistema: itens já registrados ou removidos são considerados resolvidos, o estado é relido ao ativar o app e uma nova verificação automática ocorre após uma breve espera ao alternar o interruptor (#450).

## Correções

### Painel e barra de menus

- Na primeira abertura, o painel não mostra mais o resumo colado no topo com uma grande área vazia abaixo; após o despertar do sistema ou o acendimento tardio de uma tela externa, a barra de menus e o painel refazem a atualização pós-despertar (#459).
- Os anéis de CPU/GPU/memória/SSD do painel mostram `--` antes da primeira amostra em vez de um 0% falso; métricas ausentes recebem uma leitura extra após 0,4 s, então abrir o painel não espera mais o próximo ciclo.
- Corrigida a seta de expansão do Wi-Fi que não era clicável.
- A marca de seleção nos detalhes do Wi-Fi é atualizada imediatamente após trocar de rede (#460).
- Corrigida a linha de versão no menu de contexto que podia ser recolhida no macOS 26 e posteriores.
- Otimizada a posição dos indicadores superiores quando o ícone da barra de menus tem menos de 26 pt.

### Monitoramento

- Restaurada a amostragem dos principais apps com uso de GPU: não é mais limitada pela arquitetura da CPU, oferece suporte a versões do macOS que expõem o tempo acumulado de GPU diretamente no nó cliente e eleva o limite do intervalo de amostragem para 60 segundos.

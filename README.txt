AZART TWEAKS v1.1
Otimizador de desempenho para jogos - Windows 10/11 (PowerShell)

COMO USAR
1. Extraia TODO o conteúdo do .zip para uma pasta (botão direito no .zip > Extrair tudo).
   Não execute de dentro do zip: o script não será encontrado.
2. Dê dois cliques em Iniciar_Azart.bat e aceite o pedido de administrador.
3. Menu [1] mostra os componentes do PC e o perfil recomendado para ele. Menu [A] aplica esse perfil
   automaticamente (você revisa a lista antes). Menu [2] é onde você escolhe item por item.
   Dica: ligue o [8] Modo simulação antes, para ver o que seria feito sem alterar nada.
4. Ao terminar, use REINICIAR (não "Desligar"), por causa da Inicialização Rápida do Windows.

RODAR DIRETO PELO POWERSHELL (SEM BAIXAR O .ZIP)
Abra o PowerShell e cole:
    irm https://raw.githubusercontent.com/pedroazart/Azart-Tweaks/main/Azart_Tweaks.ps1 | iex
O Azart pede permissão de administrador e abre numa janela própria. É o mesmo código do .zip
(o .bat não é usado nesse modo). Se aparecer erro com caracteres estranhos no começo, use:
    iex ((irm https://raw.githubusercontent.com/pedroazart/Azart-Tweaks/main/Azart_Tweaks.ps1).TrimStart([char]0xFEFF))
Esse comando baixa e executa código da internet: leia o Azart_Tweaks.ps1 no GitHub antes de rodar.

AVISOS DO WINDOWS (SmartScreen / Defender)
O script não é assinado digitalmente, e o .bat usa -ExecutionPolicy Bypass. Por isso o
SmartScreen ou o Defender podem reclamar, principalmente em arquivos baixados da internet.
Se o Windows bloquear, clique com o botão direito no .zip > Propriedades > Desbloquear,
e extraia de novo. O código é aberto e legível: abra o .ps1 e o .bat no Bloco de Notas e leia
antes de executar.

CONFERIR A INTEGRIDADE (SHA-256)
No PowerShell, dentro da pasta extraída:
    Get-FileHash .\Azart_Tweaks.ps1 -Algorithm SHA256
Compare com o SHA256SUMS.txt (ignorando maiúsculas/minúsculas). O hash do .zip em si deve
ser conferido com o valor publicado por quem distribuiu o arquivo.

PERFIL AUTOMÁTICO (NOVO NA v1.1)
O Azart lê os componentes do PC (notebook ou desktop, CPU, RAM, GPU, tipo de disco e versão do
Windows) e monta a lista de otimizações que combina com aquela máquina. Use o menu [A], o final do
menu [1] ou a tecla P dentro do menu [2]. Você sempre revisa a lista antes de aplicar.
Exemplos do que muda de um PC para outro:
  - Notebook: não ativa o plano Desempenho Máximo nem desliga o Power Throttling (bateria e calor).
  - Ryzen X3D: não força o plano Desempenho Máximo. Nos Ryzen 9 X3D (2 CCDs) também mantém o Modo de
    Jogo e o Xbox Game Bar intactos, que a AMD usa para escolher os núcleos com 3D V-Cache.
  - 16 GB de RAM ou mais: mantém o núcleo do Windows na RAM. Com 8 GB ou menos: desliga apps em
    segundo plano da Loja e transparência.
  - RTX série 40/50: liga o HAGS (necessário para o Frame Generation). Nas demais GPUs fica desmarcado.
  - Sem GPU dedicada: desliga o efeito de transparência.
  - Windows 11 22H2+: liga as otimizações para jogos em janela.
  - HDD no C:: mantém o SysMain e pula o TRIM.

O QUE O AZART FAZ
Marcados por padrão (tecla A no menu [2]):
  - Ponto de restauração (se a Restauração do Sistema estiver desligada, pergunta antes de ligar)
  - Plano de energia "Desempenho Máximo" (pergunta antes em notebook)
  - Modo de Jogo ligado, Game DVR desligado, pop-ups do Xbox Game Bar desligados
  - Prioridade multimídia para jogos (MMCSS)
  - Aceleração do mouse desligada
  - Limpeza de temporários com mais de 2 dias e cache DNS
  - Telemetria: serviços, tarefas agendadas e relatório de erros
  - TRIM no C: (somente se for SSD)
  - Dicas da placa de vídeo (apenas informativo)
Opcionais (vêm desmarcados; o resultado varia de PC para PC ou o ganho é pequeno):
  - Otimizações de tela cheia, HAGS, otimizações para jogos em janela (Windows 11 22H2+)
  - Power Throttling, DisablePagingExecutive (RAM >= 16 GB), resolução de timer global (Windows 11)
  - MPO desligado (só para microtravamentos ou tela piscando), latência TCP, silenciar notificações
  - Separação de prioridade de CPU, apps em segundo plano da Loja, efeito de transparência
  - Política de telemetria, SysMain, Inicialização Rápida, fechar apps pesados agora

O QUE O AZART NÃO FAZ
Não mexe no Log de Eventos, no Windows Update, no Defender, no Assistente de Compatibilidade,
em VBS/HVCI (Integridade de Memória) nem em mitigações de CPU. Se o HVCI estiver ligado, só avisa.
A lista de programas de inicialização [5] é somente leitura.

DESFAZER
Cada valor alterado é salvo antes da mudança (inclusive o fato de ele não existir). No menu [7]
você desfaz item por item ou tudo, e o Azart restaura exatamente o estado anterior: registro,
serviços (com o tipo de inicialização original), tarefas agendadas e plano de energia.
Se o Azart ligou a Restauração do Sistema, ele pergunta se você quer desligá-la de novo
(atenção: desligar apaga os pontos de restauração existentes).

MEDIÇÃO
Ao aplicar otimizações pela primeira vez, o Azart salva RAM em uso, número de processos e de
serviços em execução. O menu [6] compara com o estado atual. Isso mede carga em segundo plano,
não FPS; para comparar de forma justa, meça logo após reiniciar.

ARQUIVOS DO AZART
%ProgramData%\AzartTweaks\state.json   backup dos valores originais (necessário para desfazer)
%ProgramData%\AzartTweaks\azart.log    registro de tudo o que foi feito
%ProgramData%\AzartTweaks\backup\       cópias arquivadas do state.json

Não apague o state.json se ainda quiser desfazer as otimizações.

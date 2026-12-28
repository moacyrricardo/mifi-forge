<!--
  Português (Brasil): tradução de docs/index.md (o texto canônico, em inglês). docs/pt-br/index.html
  monta este texto no visual do mifi-forge (assets/site.css e assets/site.js, compartilhados pelas três
  páginas); edite os dois juntos e acompanhe as mudanças da página em inglês. As imagens ficam em
  docs/assets/ e são só capturas com dados de demonstração (sufixo -pt): nunca de um aparelho real.
-->

# mifi-forge

**Uma interface web melhor e controles de verdade para roteadores 4G MiFi MSM8916 baratos, no firmware original.**

Interface web pensada para o celular, SMS, uma página de bateria precisa, controle de acesso dos
dispositivos conectados e, novidade da v0.2.0, um repetidor Wi-Fi. Nada é gravado na flash, e um
comando desfaz tudo.

Selos: Firmware Android 4.4 original, nada gravado · MF800 / MSM8916 · Novo: repetidor Wi-Fi · GPL-3.0

Idiomas: [English](../index.html) · **Português (Brasil)** · [中文](../zh/index.html)

## Instalação

Um comando via USB, a partir de um computador com Linux ou macOS com `adb` e `curl`:

```sh
git clone https://github.com/moacyrricardo/mifi-forge.git
cd mifi-forge
./install.sh --reboot
```

Depois abra **http://192.168.100.1/** e entre com a senha de administrador. Versões:
[GitHub Releases](https://github.com/moacyrricardo/mifi-forge/releases). Para desfazer: `./uninstall.sh`.

Imagem principal (dados de demonstração, assets/uplink-connected-crop-pt.png): a página Origem da
internet, repetindo uma rede chamada "HomeNet".

## O que você ganha

*O que falta no painel original, no firmware que você já tem.*

- **Interface feita para o celular** — barra de abas embaixo no celular, menu lateral no notebook.
  Tema claro e escuro, em English, Português (Brasil) e 中文. Cada alteração do Wi-Fi é confirmada
  lendo de volta o que foi salvo.
- **Dispositivos conectados** — lista ao vivo, apelidos, desconectar, bloquear e uma lista de
  permissão. O dispositivo que você está usando não consegue se trancar para fora.
- **SMS** — caixa de entrada com conversas e contador de não lidas; envie e responda, com
  confirmação da rede e sem envio duplicado ao tentar de novo.
- **Bateria** — % exata, estado da carga, consumo, estimativa de tempo restante e um gráfico de 24 h.
- **Repetidor Wi-Fi** (novo) — conecte a uma rede Wi-Fi de 2,4 GHz e compartilhe pelo roteador. Três
  modos: *Só 4G*, *Só Wi-Fi*, *Wi-Fi com 4G de reserva*, com um watchdog que volta para o 4G.
- **Desfaça com um comando** — nada é gravado na flash; a única mudança fora de `/data` é uma linha
  protegida em um script de boot, com backup antes. `./uninstall.sh` volta ao original.

Capturas (dados de demonstração): Visão geral (tema claro), Visão geral (tema escuro), Dispositivos
conectados no modo lista de permissão.

## Como funciona

*Ao lado do app do fabricante, não no lugar dele.*

**Ao lado do app do fabricante**
- O app original continua cuidando do `/ajax`, do watchdog do 4G, dos LEDs, do botão de reset e das
  atualizações OTA.
- Um gancho de boot reaplica a nova interface depois que o app restaura a dele, a cada inicialização.
- O **nui-api**, um pequeno CGI busybox com root em `192.168.100.1:8088` (só na rede local, mesma
  senha de administrador), adiciona SMS, bateria, controle de acesso e o repetidor.

**O caminho do repetidor**
Caminho: celular → hotspot (`wlan0`, `hostapd` original) → MiFi (NAT, tabela de rotas própria) →
Wi-Fi de casa (`wlan1`, cliente) → internet, com o 4G de reserva.
- Um único rádio de 2,4 GHz faz as duas coisas: o hotspot muda para o canal da rede de casa.
- O app do fabricante é modificado no seu computador durante a instalação, para sair da frente
  enquanto o repetidor usa o rádio. O original em `/system` fica intacto.
- Um watchdog testa a rede de origem a cada 5 s, reconecta e, no modo *Wi-Fi com 4G de reserva*,
  volta para o 4G.
- A rede de origem é tratada como não confiável: nada nela consegue abrir uma conexão com o roteador.

## Medições

*Um aparelho, um local* — MF800-V2.4 · um celular no roteador · um roteador doméstico em 2,4 GHz.

| O quê | Resultado |
|---|---|
| Teste de velocidade pelo repetidor | **13 Mbps** de download · **25 Mbps** de upload · **11 ms** de latência em repouso |
| Antes de o hotspot usar 802.11n/WMM | ~1,5 Mbps |
| Tempo no ar repetindo | **> 2 dias**, sem reiniciar |
| Entrar em uma rede | cerca de **20 s** até confirmar |

Sua velocidade depende do sinal da rede de origem e do canal; a página avisa abaixo de −70 dBm.

## Instalação, passo a passo

1. **Instale as ferramentas.** `adb` e `curl`. Para o repetidor, também um JDK 17+, `openssl` e
   `python3`; sem eles o repetidor é pulado e todo o resto é instalado.
   ```sh
   sudo apt install adb curl openjdk-17-jdk-headless openssl python3
   ```
2. **Rode o instalador** com o roteador ligado no USB. Ele mesmo ativa a depuração USB, confere o
   aparelho e para se algo não bater. Variantes (uma chave na página):
   ```sh
   ./install.sh --reboot                # tudo
   ./install.sh --reboot --no-repeater  # sem o repetidor Wi-Fi
   ./install.sh --no-sms                # sem as partes de SMS
   ```
3. **Abra http://192.168.100.1/** e entre com a senha de administrador. Se a página antiga aparecer,
   force a atualização (Ctrl+Shift+R).
4. **Opcional: conecte a uma rede Wi-Fi.** *Origem da internet* → *Buscar redes* → *Rede oculta…*,
   digite o nome e a senha, *Entrar e reiniciar o Wi-Fi*. Guia completo (em inglês):
   [docs/repeater.md](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/repeater.md).

## Onde o projeto está

Testado em um MF800-V2.4 com um chip ativo. Outras placas da família (UZ801, UFI001C, UF896, H807)
devem funcionar, mas ainda não foram testadas.

- ✓ Nova interface, mantida após reinícios
- ✓ Envio e recebimento de SMS, proteção contra envio duplicado
- ✓ Página de bateria, leituras ao vivo e histórico
- ✓ Desconectar / bloquear / desbloquear, lista de permissão
- ✓ Atualizações pelo `install.sh`, incluindo a atualização do repetidor de ponta a ponta
- ✓ Repetidor: conectado a uma rede doméstica, no ar por > 2 dias, com um celular navegando por ele
- ✓ Repetidor: LED do Wi-Fi aceso, funciona na bateria
- ☐ Repetidor: volta para o 4G (o chip estava sem dados durante os testes)
- ☐ Repetidor: testes de isolamento da rede de origem, mudança de endereço em conflito de sub-rede,
  disputa da proteção do firewall
- ☐ Repetidor: botão de reset durante a repetição, várias horas seguidas na bateria
- ☐ `uninstall.sh` de ponta a ponta; `install.sh` em um aparelho nunca modificado
- ☐ Outras placas da família

Legenda: ✓ verificado no aparelho · ☐ ainda não verificado no hardware.

## Rodapé

**mifi-forge**: forjando um MiFi melhor a partir do que você já tem. Não oficial; o aparelho é seu, o
risco também.

[GitHub](https://github.com/moacyrricardo/mifi-forge) ·
[Versões](https://github.com/moacyrricardo/mifi-forge/releases) ·
[Guia do repetidor](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/repeater.md) ·
[Como funciona](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/architecture.md) ·
[Spec 001: repetidor Wi-Fi](https://github.com/moacyrricardo/mifi-forge/blob/main/specs/001-done-wifi-repeater.md) ·
[Créditos](https://github.com/moacyrricardo/mifi-forge#prior-work-and-credits) ·
[Relatar um problema](https://github.com/moacyrricardo/mifi-forge/issues) ·
[GPL-3.0](https://github.com/moacyrricardo/mifi-forge/blob/main/LICENSE)

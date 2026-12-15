# DroidDock

Transforma um celular Android numa segunda tela estendida do Mac, pelo cabo USB ou pelo Wi-Fi.

- O Mac cria uma tela virtual do tamanho do celular, captura essa tela e manda o vídeo em H.264.
- O toque no celular vira mouse no Mac: toque = clique, arrastar, toque longo = botão direito, dois dedos = rolagem.
- Um botão no canto troca entre a tela estendida e a tela principal do Mac.
- Texto copiado num aparelho fica pronto para colar no outro.

Só usa APIs do sistema (ScreenCaptureKit, VideoToolbox, Network.framework, MediaCodec), sem bibliotecas de terceiros.

## Requisitos

- **Mac:** macOS 14 ou mais novo, Apple Silicon, Command Line Tools (`xcode-select --install`). Para o USB, `adb` (`brew install android-platform-tools`).
- **Android:** Android 8 ou mais novo (testado no Android 10 e 14). Para compilar: JDK 17 e o Android SDK (plataforma 36).

## Mac

```sh
cd mac
./build-app.sh          # gera build/DroidDock.app
open build/DroidDock.app
```

O app fica só na barra de menu. Na primeira vez o macOS pede três permissões: Gravação de Tela, Acessibilidade (para o toque mover o mouse) e Rede Local (para o Wi-Fi).

Para desenvolver, rode pelo terminal: `swift build && .build/debug/droiddock serve` (`--bitrate 12` muda a taxa em Mbit/s, `--no-hidpi` desliga o modo Retina da tela virtual).

## Android

```sh
cd android
echo "sdk.dir=/caminho/do/android-sdk" > local.properties
./gradlew :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

## Uso

1. Abra o DroidDock no Mac.
2. No celular, toque em **Conectar por USB** (com a depuração USB ligada). O Mac liga o `adb reverse` sozinho.
3. Para usar o Wi-Fi, conecte uma vez pelo USB: isso pareia o celular. Depois **Conectar por Wi-Fi** acha o Mac na rede sozinho.

Voltar desconecta. O volume + mostra a latência. A tela virtual some 5 s depois que o celular desconecta.

## Observações

- A tela virtual usa uma API privada do macOS (`CGVirtualDisplay`), isolada em `mac/Sources/VirtualDisplay`. Ela pode mudar numa atualização do macOS. O plano B é uma tela criada pelo BetterDisplay ou um plugue HDMI dummy.
- No Wi-Fi, o pareamento impede que outro aparelho conecte ou controle o mouse, mas o vídeo não é criptografado: na mesma rede, alguém capturando o tráfego conseguiria ver a tela.
- O formato das mensagens entre Mac e Android está em [protocol.md](protocol.md).

## Licença

MIT, veja [LICENSE](LICENSE).

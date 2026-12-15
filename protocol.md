# Protocolo DroidDock

Um único fluxo TCP. Porta padrão **27200**, em todas as interfaces do Mac. `TCP_NODELAY` ligado nos dois lados.

- **USB:** o Mac roda `adb reverse tcp:27200 tcp:27200`; o Android conecta em `127.0.0.1:27200`.
- **Wi-Fi:** o Mac anuncia `_droiddock._tcp` por mDNS; o Android acha o IP (ou o usuário digita) e conecta nele.

Pareamento: conexão de 127.0.0.1 (USB) é aceita sempre e recebe um PAIR com o código do Mac.
Pela rede, o HELLO precisa trazer esse código; sem ele, o Mac responde ERROR e fecha. Uma conexão
só substitui a ativa depois de um HELLO aceito, e é fechada se não mandar HELLO em 5 s.

Cada mensagem: `tipo (1 byte) | tamanho do conteúdo (4 bytes, big-endian) | conteúdo`.
Inteiros em big-endian.

| Tipo | Código | Direção | Conteúdo |
|---|---|---|---|
| HELLO | 1 | Android → Mac | largura u32, altura u32, taxa de atualização u32 (Hz), codecs u8 (bit 0 = H.264, bit 1 = HEVC), código de pareamento (16 bytes, ausente se ainda não pareou) |
| CONFIG | 2 | Mac → Android | largura u32, altura u32, codec u8 (0 = H.264), tela u8 (0 = estendida, 1 = principal do Mac) |
| VIDEO | 3 | Mac → Android | timestamp u64 (µs, relógio do Mac), flags u8 (bit 0 = keyframe), frame H.264 em Annex B |
| KEYFRAME_REQ | 4 | Android → Mac | vazio |
| TOUCH | 5 | Android → Mac | tipo u8 (0 = aperta, 1 = move, 2 = solta, 3 = rolagem, 4 = clique direito), x f32, y f32 (0 a 1 na tela; na rolagem, o deslocamento do dedo em fração da tela) |
| PING | 6 | Android → Mac | relógio do Android u64 (µs), a cada 1 s |
| PONG | 7 | Mac → Android | o u64 do PING + relógio do Mac u64 (µs, mesmo relógio do timestamp do VIDEO) |
| PAIR | 8 | Mac → Android | código de pareamento (16 bytes); só pelo USB |
| ERROR | 9 | Mac → Android | motivo em UTF-8; o Mac fecha a conexão em seguida. Antes do CONFIG = HELLO recusado (o Android tenta de novo). Depois do CONFIG = outro aparelho tomou o lugar (o Android para de reconectar). |
| SWITCH | 10 | Android → Mac | u8: 1 = mostrar a tela principal do Mac (reduzida para caber no celular), 0 = a tela estendida. O Mac responde com CONFIG novo e um keyframe; o toque passa a mover o mouse na tela mostrada. A escolha vale para as próximas conexões até mudar de novo. |
| CLIPBOARD | 11 | os dois sentidos | texto copiado, UTF-8, até 1 MiB. Mac: manda quando o changeCount da área de transferência muda (olhado a cada 0,5 s) e, ao conectar, o que foi copiado enquanto estava longe, 1 s depois do HELLO. Android: manda ao conectar, ao ganhar foco e quando a área muda com o app aberto (o Android 10+ só deixa ler em foco), se o horário da cópia mudou. Quem recebe não devolve o mesmo texto. Se os dois copiaram enquanto desconectados, vale a do Android. |

Sequência: o Android conecta, manda HELLO e KEYFRAME_REQ. O Mac cria a tela virtual no
tamanho do HELLO (ou reaproveita a que existe, se o tamanho for o mesmo), responde CONFIG
(e PAIR, no USB) e passa a mandar VIDEO. Sem Android por 5 s, a tela virtual é fechada. Cada VIDEO é
um frame inteiro; todo keyframe vem com SPS/PPS na frente. Tela parada = nenhum VIDEO.
Se cair, o Android reconecta a cada 1 s e repete a sequência.

Atraso acumulado: se, ao ler um VIDEO, já houver no socket mais que ~4 frames médios esperando,
o Android descarta os frames até um keyframe e pede KEYFRAME_REQ.

Latência: com o PONG de menor RTT o Android estima o relógio do Mac (offset = mac − (envio + RTT/2)) e mede, para cada frame, captura → chegada e captura → decodificado.

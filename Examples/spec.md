# Fila de notificações

A fila entrega notificações de produto em segundo plano. A API deve confirmar o pedido em **até 200 ms** e delegar o envio a um worker.

## Fluxo de entrega

1. A API valida o destinatário e registra a solicitação.
2. O worker processa o trabalho e registra o resultado de cada tentativa.
3. Uma falha transitória volta à fila. Uma falha permanente encerra a entrega.

![Fluxo da API até a fila e o worker](fluxo.png)

```mermaid
flowchart LR
    accTitle: Fluxo de retentativas
    Pedido --> Fila --> Worker
    Worker --> Resultado{Resultado}
    Resultado -->|Falha transitória| Fila
    Resultado -->|Sucesso ou falha permanente| Histórico
```

## Retentativas

O worker aguarda 30 segundos antes da primeira retentativa. O atraso dobra a cada falha e o processamento termina após cinco tentativas.

| Resultado | Ação do worker |
| :--- | :--- |
| Sucesso | Marcar como entregue |
| Falha transitória | Agendar nova tentativa |
| Falha permanente | Registrar o motivo e encerrar |

> A mesma chave de idempotência pode ser enviada novamente por até 24 horas.

## Critérios de aceite

- [ ] Uma solicitação duplicada cria somente um trabalho.
- [ ] As falhas permanentes podem ser consultadas por ID.
- [ ] O resultado da última tentativa aparece no histórico.

```json
{ "notificationId": "n-147", "status": "queued" }
```

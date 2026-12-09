# Messaging Adapter Rules (`internal/<context>/adapters/messaging/<broker>/`)

Rules for broker producers and consumers (`kafka/`, `rabbitmq/`, `pubsub/`).

---

## 1. Boundaries & Responsibilities

- **Broker isolation**: Keep broker serialization, envelope/header handling, consumer loops, and ack/nack/retry logic strictly inside the messaging adapter.
- **Delegate business rules**: Consumers must invoke `application/<usecase>` services via narrow interfaces (ISP); never embed domain rules or storage calls inside a consumer handler.
- **Producers as outbound ports**: Producers implement segregated `domain/ports` interfaces (e.g., `ports.OrderItemWriter`, `ports.EventPublisher`) with compile-time assertions (`var _ ports.<Port> = (*Producer)(nil)`), making them swappable with SQL or HTTP adapters in `cmd/bootstrap/app`.
- **Validation & logging**: Follow the same `Options` + `utils.ValidateRequired` constructor validation and structured `InfoCtx`/`ErrorCtx`/`DebugCtx` lifecycle logging used by `storage/` and `client/` adapters.

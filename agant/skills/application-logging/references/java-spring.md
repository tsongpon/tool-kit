# Java / Spring Boot

Check the Spring Boot version first, because it decides the approach.

## JSON output

**Spring Boot 3.4+** has structured logging built in:

```yaml
spring:
  application:
    name: payment-service
logging:
  structured:
    format:
      console: ecs   # or logstash, gelf
    ecs:
      service:
        version: ${APP_VERSION:unknown}
        environment: ${APP_ENV:local}
```

MDC entries and SLF4J key-value pairs are included automatically. ECS uses its own names (`log.level`, `service.name`); accept them rather than fighting the format.

**Older versions:** use `logstash-logback-encoder` in `logback-spring.xml`, at a version compatible with the project's Java and Logback.

## Call sites

SLF4J 2.x (Spring Boot 3+):

```java
log.atError()
   .addKeyValue("event", "payment.posting.failed")
   .addKeyValue("payment_id", paymentId)
   .addKeyValue("error_code", "CORE_TIMEOUT")
   .addKeyValue("attempts", attempts)
   .setCause(e)
   .log("Payment posting failed after retries");
```

SLF4J 1.7 (Spring Boot 2.x) has no fluent API. With logstash-logback-encoder:

```java
import static net.logstash.logback.argument.StructuredArguments.kv;

log.error("Payment posting failed after retries {} {}",
    kv("event", "payment.posting.failed"), kv("payment_id", paymentId), e);
```

The exception goes last with no placeholder of its own; otherwise the stack trace is lost.

## One place for exceptions

```java
@RestControllerAdvice
class ApiExceptionHandler {
    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    @ExceptionHandler(BusinessException.class)
    ProblemDetail business(BusinessException e) {
        log.atInfo()
           .addKeyValue("event", "request.rejected")
           .addKeyValue("error_code", e.getCode())
           .log("Request rejected by business rule");
        return ProblemDetail.forStatus(HttpStatus.UNPROCESSABLE_ENTITY);
    }

    @ExceptionHandler(Exception.class)
    ProblemDetail unexpected(Exception e) {
        log.atError()
           .addKeyValue("event", "request.failed")
           .setCause(e)
           .log("Unhandled exception");
        return ProblemDetail.forStatus(HttpStatus.INTERNAL_SERVER_ERROR);
    }
}
```

`BusinessException` stands for the project's own type. A catch-all handler also catches Spring's own 4xx exceptions; extend `ResponseEntityExceptionHandler` or handle them separately so they do not become 500s.

## Trace context

Micrometer Tracing or the OpenTelemetry Java agent puts trace IDs in MDC. Use whichever the project has, not both. The key names differ (`traceId` versus `trace_id`), so check real output.

- **Kafka (Spring Boot 3.x with Micrometer):** set `spring.kafka.template.observation-enabled` and `spring.kafka.listener.observation-enabled` to `true`. The Java agent does its own Kafka instrumentation.
- **Async:** MDC is thread-local and does not follow work to another thread. With Spring Framework 6.1+, register a `ContextPropagatingTaskDecorator` bean, which Boot applies to its auto-configured executor. Executors created by hand need the decorator set explicitly. `CompletableFuture.supplyAsync` without an executor uses the common pool and loses context.
- **Custom MDC values:** always clean up, because pooled threads are reused and stale values mislabel later requests:

```java
try (var ignored = MDC.putCloseable("loan_id", loanId)) {
    process();
}
```

## Kafka consumers

`DefaultErrorHandler` handles retries and logs. Let the exception propagate and put custom logging in the recoverer, rather than logging in the listener as well.

## Masking

- logstash-logback-encoder: `MaskingJsonGeneratorDecorator`, by path or value pattern.
- Spring Boot 3.4+ structured logging: a `StructuredLoggingJsonMembersCustomizer`; use `logging.structured.json.exclude` to drop fields.
- Exclude sensitive fields from `toString()`: `@ToString.Exclude` with Lombok. Records print every component, so override `toString()` on records holding sensitive data.

Add a test that logs a fake secret and asserts it is absent from the output.

## Runtime level

```bash
curl -X POST localhost:8080/actuator/loggers/com.example.payment \
  -H 'Content-Type: application/json' -d '{"configuredLevel":"DEBUG"}'
```

Expose the `loggers` endpoint only with authentication. The change affects one instance and is lost on restart.

# Inbound Handler Adapter Rules (`internal/<context>/adapters/handler/<protocol>/`)

Rules for inbound protocol adapters (`http/`, `grpc/`, `soap/`, `graphql/`).

---

## 1. File Naming, Scaling & DTO Pairing

- Avoid filename stuttering when the folder/package path already provides context:
  - **Small context (1–3 cohesive endpoints)**:
    - Main implementation: `handler.go`
    - DTOs & mapping: `handler_dto.go` *(never inline DTOs in handler logic and never use a generic `dto.go`)*
    - Tests: `handler_test.go`
  - **Multi-endpoint context (4+ endpoints or independent operations)**:
    - **Avoid a "God Handler"**: Never cram 5–8+ `UseCase` dependencies into a single `Handler` struct and `Options`. Keep one protocol package (`adapters/handler/http/`), and split into **one focused handler struct per operation (or cohesive sub-resource)** so each struct injects only its own `UseCase` + `Logger` and owns its own `decode`, `resolveError`, `encode`, and `logHTTPDebug`:
      ```text
      adapters/handler/http/
      ├── common.go          # Near-zero: ONLY shared package types (ErrorResponse, errorMapping, httpHandlerTrace) + withTraceID
      ├── <op>.go            # Focused <Op>Handler struct (own UseCase, Logger, local errorMappings, decode, resolveError, encode)
      ├── <op>_dto.go        # Exported request/response DTOs & mappers for <op>
      └── <op>_test.go       # Isolated tests for <op>
      ```
    - **Keep `common.go` near-zero (blast-radius rule)**: Restrict `common.go` strictly to package-level structs (`ErrorResponse`, `errorMapping`, `httpHandlerTrace`) and `withTraceID`. Keep `decode`, `encode`, `resolveError`, `logHTTPDebug`, and `[]errorMapping` on each handler struct so editing one endpoint has zero blast radius on sibling endpoints and satisfies `argument-limit <= 4`.
    - **Bounded-context sanity check**: If a generic verb context (e.g., `validate`) accumulates many endpoints that share no domain models or sentinel errors, first check whether they are actually separate `internal/<context>/` bounded contexts.

---

## 2. Handler Discipline

- **Library-agnostic router & logger injection (use repo libs or ask)**: Use the router/framework and logger interfaces already configured in `go.mod` (for example, stdlib `net/http` + `logger.ILogger` when present); if no router or logger library is chosen in a new repo, **ask the user** before introducing one.
- **Route registration lives in `cmd/bootstrap/app/`**: Keep handlers decoupled from `*http.ServeMux` or router frameworks. Expose standard handler methods (`func (h *CreateHandler) Handle(w http.ResponseWriter, r *http.Request)`) and wire routes, URL prefixes, and per-route middleware in `cmd/bootstrap/app/<context>.go`.
- **Use-case contracts (DIP + ISP)**: Depend on the driving `UseCase` interfaces exported by `application/<usecase>/service_contract.go` (e.g., `create.UseCase`, `get.UseCase`, `cancel.UseCase`) rather than concrete `*Service` structs so HTTP, gRPC, workers, and CLI share the exact same contract.
- **Constructor & validation**: Accept `Options{..., Logger}` and validate required dependencies with `utils.ValidateRequired` (`errs.ErrMissingValue`).
- **Separate, exported DTOs (`<file>_dto.go`)**: Define request/response structs with JSON/proto tags strictly in `handler_dto.go` (or `<file>_dto.go`) inside the handler package and convert explicitly to/from `application` `Command`/`Query` and `Result` DTOs (never bind directly to `domain/model` entities). Export request/response DTO structs (e.g., `CreateOrderRequest`, `OrderResponse`, `ErrorResponse`) so Swagger/OpenAPI generators (`swag`) resolve clean schema names while remaining scoped inside `internal/`.
- **Input hardening (`decode`)**:
  - Each handler owns a typed `decode` method (e.g., `decode(ctx, w, r) (CreateOrderRequest, error)` or `decode(ctx, r) (string, error)`).
  - Bound request body sizes via `http.MaxBytesReader(w, r.Body, <op>MaxRequestSize)`.
  - Reject unknown fields via `dec.DisallowUnknownFields()` when strict payloads apply.
  - Reject trailing JSON data after the primary object (`dec.Decode(&struct{}{})` must return `io.EOF`).
  - **Always wrap with a sentinel (`%w`)**: Translate `*http.MaxBytesError` (`errors.As`) into `fmt.Errorf("%w: %w", errs.ErrPayloadTooLarge, err)` (`413`) and malformed/unknown-field/trailing/missing-param errors into `fmt.Errorf("%w: %w", errs.ErrBadRequest, err)` (`400`), logging `WarnCtx` inside `decode` because the failure originated in the handler.
- **Traceability (`CtxTraceID` & `X-Trace-ID`)**: At the entry of every inbound handler method (or shared HTTP middleware), read `X-Trace-ID` from the incoming request headers (generating one via `utils.NewUUID()` if absent/blank), attach it to `ctx` via `context.WithValue(r.Context(), constants.CtxTraceID, traceID)`, and echo `X-Trace-ID` on the response header so clients and every downstream `*Ctx` log across `handler`, `application`, `storage`, and `client` share the same `traceID`.
- **Swagger / OpenAPI annotations (when `swag` is used)**: When the repository uses `swaggo/swag`, document every HTTP handler endpoint with `swag` godoc annotations (`@Summary`, `@Description`, `@Tags`, `@Accept`/`@Produce`, `@Param`, `@Success`, `@Failure`, `@Router`) referencing the exported `<op>_dto.go` request/response structs and every mapped HTTP status code. Do not add unused `swag` comments to repos that do not use `swag`.
- **Standard Handler Logging, Error Resolution & Encoding**:
  1. `InfoCtx` on entry (`constants.LogStarted` + safe identifiers).
  2. Declare `var err error` before `defer` so `defer h.logHTTPDebug(...)` (`DebugCtx`) captures `http_method`, `http_path`, `request_headers` and `response_headers` (always sanitized via `utils.SanitizeHeaders` — never log raw `r.Header` or `w.Header()`), `request_body`, `response_status_code`, `response_body`, `duration_ms`, and `error` (when non-nil) without an extra `opErr` variable.
  3. **No duplicate failure logs**: `decode` logs `WarnCtx` when inbound input fails; when `Execute(...)` fails, the failing downstream layer (`application`/`storage`/`client`) has already logged the error with the same `traceID`, so the handler does **not** log a duplicate `WarnCtx`/`ErrorCtx`.
  4. **Pure `resolveError(err)` + single `encode(w, status, payload)`**: `resolveError(err error) (int, ErrorResponse)` is a pure 1-parameter mapper over the endpoint's local `[]errorMapping` (distinguishing inbound `errs.ErrBadRequest` → `400` and `errs.ErrPayloadTooLarge` → `413` from outbound `errs.ErrExternalBadRequest` → `502`, returning clean controlled messages, never raw wrapped `err.Error()`; see [errors.md](../../errors.md)). `encode` is the sole method writing headers and JSON to `http.ResponseWriter`.
  5. `InfoCtx` on success (`constants.LogSuccess`).

---

## 3. Canonical Handler Skeleton

### Minimal `common.go` (Package Types & Trace ID Only)

```go
type ErrorResponse struct {
	Error string `json:"error"`
}

type errorMapping struct {
	target  error
	status  int
	message string
}

type httpHandlerTrace struct {
	method      string
	path        string
	reqHeaders  http.Header
	reqBody     any
	statusCode  int
	respHeaders http.Header
	respBody    any
	duration    time.Duration
	err         error
}

func withTraceID(w http.ResponseWriter, r *http.Request) context.Context {
	traceID := strings.TrimSpace(r.Header.Get("X-Trace-ID"))
	if traceID == "" {
		traceID = utils.NewUUID()
	}
	w.Header().Set("X-Trace-ID", traceID)
	return context.WithValue(r.Context(), constants.CtxTraceID, traceID)
}
```

### Self-Contained Operation Handler (`create.go`)

```go
const (
	logTagCreate         = "ORDER_CREATE"
	createMaxRequestSize = 1 << 20 // 1 MB
)

var createErrorMappings = []errorMapping{
	{target: errs.ErrPayloadTooLarge, status: http.StatusRequestEntityTooLarge, message: errs.ErrPayloadTooLarge.Error()},
	{target: errs.ErrBadRequest, status: http.StatusBadRequest, message: errs.ErrBadRequest.Error()},
	{target: model.ErrOrderEmpty, status: http.StatusBadRequest, message: model.ErrOrderEmpty.Error()},
	{target: errs.ErrExternalBadRequest, status: http.StatusBadGateway, message: "upstream request failed"},
	{target: model.ErrInsufficientStock, status: http.StatusConflict, message: model.ErrInsufficientStock.Error()},
	{target: errs.ErrNotConnection, status: http.StatusBadGateway, message: "upstream service unavailable"},
}

// Handle processes POST /orders.
//
//	@Summary		Create a new order
//	@Description	Creates an order, reserves inventory, and persists the order and its line items.
//	@Tags			orders
//	@Accept			json
//	@Produce		json
//	@Param			request	body		CreateOrderRequest	true	"Order creation payload"
//	@Success		201		{object}	CreateOrderResponse
//	@Failure		400		{object}	ErrorResponse
//	@Failure		409		{object}	ErrorResponse
//	@Failure		413		{object}	ErrorResponse
//	@Failure		502		{object}	ErrorResponse
//	@Failure		500		{object}	ErrorResponse
//	@Router			/orders [post]
func (h *CreateHandler) Handle(w http.ResponseWriter, r *http.Request) {
	ctx := withTraceID(w, r)
	h.logger.InfoCtx(ctx, logTagCreate, constants.LogStatus, constants.LogStarted)
	start := time.Now()
	statusCode := http.StatusCreated
	var reqBody, respBody any
	var err error
	defer func() {
		h.logHTTPDebug(ctx, httpHandlerTrace{method: r.Method, path: r.URL.Path, reqHeaders: r.Header, reqBody: reqBody, statusCode: statusCode, respHeaders: w.Header(), respBody: respBody, duration: time.Since(start), err: err})
	}()

	req, err := h.decode(ctx, w, r)
	if err != nil {
		statusCode, respBody = h.resolveError(err)
		h.encode(w, statusCode, respBody)
		return
	}
	reqBody = req

	res, err := h.create.Execute(ctx, req.toCommand())
	if err != nil {
		statusCode, respBody = h.resolveError(err)
		h.encode(w, statusCode, respBody)
		return
	}

	respBody = toCreateOrderResponse(res)
	h.logger.InfoCtx(ctx, logTagCreate, constants.LogStatus, constants.LogSuccess, "orderID", res.ID)
	h.encode(w, statusCode, respBody)
}

func (h *CreateHandler) decode(ctx context.Context, w http.ResponseWriter, r *http.Request) (CreateOrderRequest, error) {
	var req CreateOrderRequest
	r.Body = http.MaxBytesReader(w, r.Body, createMaxRequestSize)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		var maxBytesErr *http.MaxBytesError
		sentinel := errs.ErrBadRequest
		if errors.As(err, &maxBytesErr) {
			sentinel = errs.ErrPayloadTooLarge
		}
		errWrap := fmt.Errorf("%w: %w", sentinel, err)
		h.logger.WarnCtx(ctx, logTagCreate, constants.LogStatus, constants.LogFailure, constants.LogError, errWrap.Error())
		return CreateOrderRequest{}, errWrap
	}
	if err := dec.Decode(&struct{}{}); !errors.Is(err, io.EOF) {
		errWrap := fmt.Errorf("%w: trailing data after JSON body", errs.ErrBadRequest)
		if err != nil {
			errWrap = fmt.Errorf("%w: trailing data: %w", errs.ErrBadRequest, err)
		}
		h.logger.WarnCtx(ctx, logTagCreate, constants.LogStatus, constants.LogFailure, constants.LogError, errWrap.Error())
		return CreateOrderRequest{}, errWrap
	}
	return req, nil
}

func (h *CreateHandler) resolveError(err error) (int, ErrorResponse) {
	for _, m := range createErrorMappings {
		if errors.Is(err, m.target) {
			return m.status, ErrorResponse{Error: m.message}
		}
	}
	return http.StatusInternalServerError, ErrorResponse{Error: "internal server error"}
}

func (h *CreateHandler) encode(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func (h *CreateHandler) logHTTPDebug(ctx context.Context, tr httpHandlerTrace) {
	attrs := []any{
		"http_method", tr.method,
		"http_path", tr.path,
		"request_headers", utils.SanitizeHeaders(tr.reqHeaders),
		"request_body", tr.reqBody,
		"response_status_code", tr.statusCode,
		"response_headers", utils.SanitizeHeaders(tr.respHeaders),
		"response_body", tr.respBody,
		"duration_ms", tr.duration.Milliseconds(),
	}
	if tr.err != nil {
		attrs = append(attrs, constants.LogError, tr.err.Error())
	}
	h.logger.DebugCtx(ctx, logTagCreate, attrs...)
}
```

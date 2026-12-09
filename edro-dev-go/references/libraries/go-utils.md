# `go-utils` Integration Reference (`github.com/edro08/go-utils`)

Canonical usage patterns and verified interfaces for Edro's shared cross-cutting Go library (`config`, `logger`, `cors`, `jwt`, `cipher`, and `client/{rest,soap}`).

## Core Integration Rules

1. **No Duplication**: Whenever `github.com/edro08/go-utils` is in `go.mod`, use its packages instead of re-implementing config loaders, `slog` wrappers, CORS headers, JWT helpers, AES/RSA primitives, or HTTP REST/SOAP clients under `kit/` or `internal/`.
2. **Interface Injection**: Inject `config.IConfig`, `logger.ILogger`, `cors.CorsMiddleware`, `rest.IClient`, and `soap.IClient` into handlers, use cases, and adapters—never concrete struct pointers (`*config.Config`, `*logger.Logger`, `*cors.Cors`, `*rest.Client`, `*soap.Client`).
3. **Composition Root Setup**: Instantiate shared concrete instances (`config`, `logger`, `rest`, `soap`, `cors`) once in `cmd/bootstrap/bootstrap.go` (or `cmd/main.go` in flatter repos, owning their lifecycle/shutdown) and inject them into `cmd/bootstrap/app` via `app.Options`.

---

## 1. Configuration (`github.com/edro08/go-utils/config`)

Thread-safe hierarchical configuration store supporting dot-separated keys and deep-merging across YAML files and structs.

```go
cfg := config.New(config.Options{
	Separator: ".", // optional; defaults to "."
})

if err := cfg.LoadFile("./config.yaml"); err != nil {
	// handle ErrReadFile / ErrParseYAML
}

// Optional: merge defaults or overrides from a Go struct
if err := cfg.LoadStruct(&defaultCfg); err != nil {
	// handle ErrMarshalStruct
}
```

### Reading & Updating (`config.IConfig`)

```go
port := cfg.GetInt("server.port")
name := cfg.GetString("server.name")
enabled := cfg.GetBool("features.metrics")
ratio := cfg.GetFloat("limits.ratio")
timeout := cfg.GetDuration("inventory.timeout")

// Fallback variants (avoid writing custom parse*OrDefault helpers):
invTimeout := cfg.GetDurationOr("inventory.timeout", 5*time.Second) // also GetStringOr, GetIntOr, GetFloatOr, GetBoolOr

endpoints := cfg.GetMapString("server.health.endpoints") // also GetMap, GetMapInt, GetMapFloat, GetMapBool
origins := cfg.GetSliceString("cors.allowedOrigins")     // also GetSlice, GetSliceInt, GetSliceFloat, GetSliceBool

if cfg.HasKey("server.health.endpoints", config.Map) { // config.Map, config.Slice, or "" for any key; also cfg.Has(key)
	keys := cfg.GetKeys("server.health.endpoints")
	_ = keys
}

_ = cfg.Unmarshal("server", &serverCfg)
_ = cfg.Set("app.version", "1.2.0")
```

---

## 2. Structured Logging (`github.com/edro08/go-utils/logger`)

`log/slog`-backed structured logger with safe idempotent file closing, optional short-path source attribution, and context attribute extraction.

```go
lvl, _ := logger.ParseLevel("INFO")       // DEBUG, INFO, WARN, ERROR, FATAL
fmtType, _ := logger.ParseFormat("JSON")  // FormatJSON ("JSON") or FormatText ("TEXT")

log, err := logger.New(logger.Options{
	MinLevel:   lvl,               // defaults to logger.INFO
	Format:     fmtType,           // defaults to logger.FormatJSON
	Output:     logger.Stdout,     // logger.Stdout, logger.File, or logger.Both
	EnableFile: false,             // if true with default Output, switches to logger.Both
	FilePath:   "./log",           // directory (auto-timestamps .log) or explicit ".log" file path
	AddSource:  false,             // trims host path to short "dir/file.go" when true
})
if err != nil {
	// handle startup error
}
defer func() {
	_ = log.Close()
}()
```

### Logging & Contextual Derivation (`logger.ILogger`)

```go
log.Info("SERVER", "status", "listening", "port", 8080)
log.Warn("STORAGE", "retry", 2, "error", err.Error())
log.ErrorCtx(ctx, "DATABASE", "error", err.Error()) // also DebugCtx, InfoCtx, WarnCtx, FatalCtx

// Derived loggers share the underlying closer safely.
// Attribute ordering: event keysVals -> ContextExtractor(ctx) -> With(...) persistent attrs at the end.
reqLog := log.With("instanceID", instanceID).WithGroup("http")
reqLog.Debug("REQUEST", "path", "/health/live")

// Fatal / FatalCtx logs at FATAL level, closes file handle, and exits with code 1
// Underlying *slog.Logger is accessible via log.Slog() when bridging stdlib APIs
```

---

## 3. CORS Middleware (`github.com/edro08/go-utils/cors`)

Pre-validates configuration (`AllowedOrigins` required; wildcard `*` forbidden on `AllowedOrigins` and `ExposedHeaders` when `AllowCredentials: true`) and handles preflight `OPTIONS` (`204 No Content`) vs disallowed origins/headers (`403`) or methods (`405`).

```go
c, err := cors.NewCors(cors.Options{
	AllowedOrigins:   []string{"https://app.example.com"},
	AllowedMethods:   []string{"GET", "POST", "PUT", "DELETE", "OPTIONS"},
	AllowedHeaders:   []string{"Content-Type", "Authorization", "X-Trace-ID"},
	ExposedHeaders:   []string{"X-Total-Count"},
	AllowCredentials: true,
	MaxAge:           3600,
})
if err != nil {
	// handle validation error (errors.Join of sentinel cors.Err* values)
}

httpServer := &http.Server{
	Addr:    ":8080",
	Handler: c.Middleware(mux),
}
```

---

## 4. JSON Web Tokens (`github.com/edro08/go-utils/jwt`)

Stateless helpers supporting `HS256`/`HS384`/`HS512`, `RS256`/`RS384`/`RS512`, `PS256`/`PS384`/`PS512`, `ES256`/`ES384`/`ES512`, and `EdDSA`, automatically setting `iat`/`nbf` and protecting reserved claims (`iss`, `sub`, `aud`, `exp`, `nbf`, `iat`, `jti`) and headers (`alg`, `typ`).

```go
// Symmetric HMAC key ([]byte), RSA (*rsa.PrivateKey), ECDSA (*ecdsa.PrivateKey), or Ed25519 (ed25519.PrivateKey)
signed, err := jwt.Sign(jwt.SignOptions{
	ID:            "token-uuid",
	Algorithm:     jwt.HS256,
	Key:           []byte("secret-key"),
	Issuer:        "auth-svc",
	Subject:       "user-123",
	Audience:      []string{"api-orders"},
	Expiration:    2 * time.Hour, // >0 sets exp; 0 omits exp; <0 returns ErrExpirationValue
	CustomHeaders: map[string]string{"kid": "key-2026-01"},
	CustomClaims:  map[string]any{"role": "admin"},
})
if err != nil {
	// handle sentinel jwt.Err* (ErrSigningMethod, ErrInvalidKey, ErrExpirationValue, ErrSignToken)
}

// Verify signature, expected algorithm, exp/nbf, and optional claims in a single pass
claims, err := jwt.Verify(jwt.VerifyOptions{
	Token:     signed,
	Algorithm: jwt.HS256,
	Key:       []byte("secret-key"),
	Issuer:    "auth-svc",      // optional
	Subject:   "user-123",      // optional
	Audience:  "api-orders",    // optional
	Leeway:    5 * time.Second, // optional
})
if err != nil {
	// handle sentinel jwt.Err* (ErrEmptyToken, ErrVerifyToken, ErrInvalidKey, ErrSigningMethod)
}

// Unverified inspection (e.g. reading "kid" header before selecting verification key)
rawClaims, headers, err := jwt.ParseUnverified(signed)
// RSA PEM helpers: ParseRSAPrivateKeyFromPEM / ParseRSAPrivateKeyFromPEMFile / ParseRSAPublicKeyFromPEM / ParseRSAPublicKeyFromPEMFile
```

---

## 5. Cryptography (`github.com/edro08/go-utils/cipher/...`)

Stateless helpers; never hardcode keys or IVs in source code.

- **AES-GCM (`cipher/aesgcm` — recommended authenticated symmetric encryption)**:
  ```go
  // key must be 16, 24, or 32 bytes (AES-128 / AES-192 / AES-256); random nonce is prepended automatically
  ciphertext, err := aesgcm.Encrypt(key, plaintext)
  decrypted, err := aesgcm.Decrypt(key, ciphertext)
  ```
- **AES-CBC (`cipher/aescbc` — PKCS#7 padded with constant-time unpad)**:
  ```go
  // key: 16/24/32 bytes; iv: 16 bytes (aes.BlockSize)
  ciphertext, err := aescbc.Encrypt(key, iv, plaintext)
  decrypted, err := aescbc.Decrypt(key, iv, ciphertext)
  ```
- **RSA OAEP-SHA256 (`cipher/rsa` — supports PKCS#1 & PKCS#8 private keys, PKIX & PKCS#1 public keys)**:
  ```go
  pubKey, err := rsa.ParsePublicKeyFromPEMFile("./keys/public.pem")   // or ParsePublicKeyFromPEM(bytes)
  privKey, err := rsa.ParsePrivateKeyFromPEMFile("./keys/private.pem") // or ParsePrivateKeyFromPEM(bytes)

  ciphertext, err := rsa.Encrypt(pubKey, plaintext)
  decrypted, err := rsa.Decrypt(privKey, ciphertext)
  ```

---

## 6. HTTP Clients (`github.com/edro08/go-utils/client/rest` & `client/soap`)

Concurrency-safe fluent HTTP clients sharing a single `*http.Client` connection pool; each `R(ctx)` builds an isolated `*Request`. Both support `Timeout`, custom `Transport` (`http.RoundTripper`), `Middlewares` (`func(http.RoundTripper) http.RoundTripper`), optional `Logger` (`logger.ILogger`), and `MaxBodySize`.

- **REST (`client/rest` — inject as `rest.IClient`)**:
  ```go
  c := rest.New(rest.Options{
  	Timeout:     10 * time.Second,
  	// Logger:   log, // Omit when the client adapter owns logHTTPDebug to avoid duplicate HTTP logs
  	Middlewares: []rest.Middleware{traceMiddleware},
  })

  var out UserResponse
  var apiErr ErrorResponse
  resp, err := c.R(ctx).
  	SetURL("https://api.example.com/v1/users").
  	SetBearerToken(token).
  	SetQueryParam("active", "true").
  	SetBody(payload). // or SetFormData / SetMultipartFormData + SetFile
  	SetResult(&out).
  	SetError(&apiErr).
  	Post()
  ```
- **SOAP (`client/soap` — inject as `soap.IClient`, supports SOAP 1.1 & 1.2 + `<Fault>` parsing)**:
  ```go
  c := soap.New(soap.Options{
  	Version:     soap.Version11, // or soap.Version12
  	Timeout:     15 * time.Second,
  	// Logger:   log, // Omit when the client adapter owns logHTTPDebug to avoid duplicate HTTP logs
  	Middlewares: []soap.Middleware{traceMiddleware},
  })

  var out GetBalanceResponse
  resp, err := c.R(ctx).
  	SetURL("https://legacy.example.com/Service.asmx").
  	SetAction("http://tempuri.org/GetBalance").
  	SetSOAPHeaders(authHeader, traceHeader). // or SetSOAPHeader(authHeader)
  	SetBody(GetBalanceRequest{AccountID: "123"}). // or SetRawEnvelope(xmlBytes)
  	SetResult(&out).
  	Send()
  // Check SOAP faults with errors.Is(err, soap.ErrFault) and errors.As(err, &faultErr)
  ```

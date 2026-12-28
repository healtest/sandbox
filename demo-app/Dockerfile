FROM mirror.gcr.io/library/golang:bookworm AS builder

WORKDIR /src
COPY go.mod main.go ./
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/demo-app .

FROM mirror.gcr.io/library/alpine:3.21
WORKDIR /app
RUN adduser -D -u 10001 demo
COPY --from=builder /out/demo-app /app/demo-app

EXPOSE 8088
USER demo

HEALTHCHECK --interval=15s --timeout=3s --start-period=3s --retries=3 CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8088/health"]

CMD ["/app/demo-app"]

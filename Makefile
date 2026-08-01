.PHONY: build build-linux build-all install test lint clean release fmt vet

# Project
MODULE   := github.com/hostingspell/hssh
VERSION  := $(shell git describe --tags --always --dirty 2>/dev/null || echo "dev")
COMMIT   := $(shell git rev-parse --short HEAD 2>/dev/null || echo "none")
DATE     := $(shell date -u +"%Y-%m-%dT%H:%M:%SZ")
LDFLAGS  := -s -w -X $(MODULE)/internal/config.Version=$(VERSION) -X $(MODULE)/internal/config.Commit=$(COMMIT) -X $(MODULE)/internal/config.Date=$(DATE)

# Output
BIN_DIR  := bin

# Go
GOFLAGS  := -trimpath
GOBUILD  := go build $(GOFLAGS) -ldflags '$(LDFLAGS)'

## build: Build both binaries for current platform
build: fmt vet
	$(GOBUILD) -o $(BIN_DIR)/hssh   ./cmd/hssh
	$(GOBUILD) -o $(BIN_DIR)/hsshd  ./cmd/hsshd

## build-linux: Cross-compile for Linux amd64
build-linux:
	GOOS=linux GOARCH=amd64 $(GOBUILD) -o $(BIN_DIR)/hssh-linux-amd64   ./cmd/hssh
	GOOS=linux GOARCH=amd64 $(GOBUILD) -o $(BIN_DIR)/hsshd-linux-amd64  ./cmd/hsshd

## build-all: Build for all target platforms
build-all: build-linux
	GOOS=linux GOARCH=arm64 $(GOBUILD) -o $(BIN_DIR)/hssh-linux-arm64   ./cmd/hssh
	GOOS=linux GOARCH=arm64 $(GOBUILD) -o $(BIN_DIR)/hsshd-linux-arm64  ./cmd/hsshd

## install: Install binaries to GOPATH/bin
install:
	go install $(GOFLAGS) -ldflags '$(LDFLAGS)' ./cmd/hssh
	go install $(GOFLAGS) -ldflags '$(LDFLAGS)' ./cmd/hsshd

## test: Run all tests
test:
	go test -race -cover ./...

## lint: Run golangci-lint
lint:
	golangci-lint run ./...

## fmt: Format all Go source files
fmt:
	go fmt ./...

## vet: Run Go vet
vet:
	go vet ./...

## clean: Remove build artifacts
clean:
	rm -rf $(BIN_DIR)
	go clean -cache

## release: Build release with goreleaser
release:
	goreleaser release --snapshot --clean

## help: Show this help
help:
	@grep -E '^##' Makefile | sed 's/## //' | column -t -s ':'

package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"os/exec"
	"regexp"
	"strings"
)

var tryCloudflareRe = regexp.MustCompile(`https://[a-z0-9-]+\.trycloudflare\.com`)

func startCloudflaredTunnel(ctx context.Context, targetURL string) (string, error) {
	bin, err := exec.LookPath("cloudflared")
	if err != nil {
		return "", errors.New("cloudflared not found in PATH; install via `winget install Cloudflare.cloudflared` (Windows) or `brew install cloudflared` (macOS), or use Tailscale / LAN IP")
	}

	cmd := exec.CommandContext(ctx, bin, "tunnel", "--url", targetURL, "--no-autoupdate")
	stderr, err := cmd.StderrPipe()
	if err != nil {
		return "", err
	}
	if err := cmd.Start(); err != nil {
		return "", fmt.Errorf("failed to start cloudflared: %w", err)
	}

	urlCh := make(chan string, 1)
	go func() {
		scanner := bufio.NewScanner(stderr)
		for scanner.Scan() {
			line := scanner.Text()
			if m := tryCloudflareRe.FindString(line); m != "" {
				select {
				case urlCh <- strings.TrimSpace(m):
				default:
				}
			}
		}
		_ = cmd.Wait()
	}()

	select {
	case u := <-urlCh:
		return u, nil
	case <-ctx.Done():
		return "", ctx.Err()
	}
}

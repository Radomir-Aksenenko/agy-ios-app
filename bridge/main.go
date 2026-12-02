package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
)

type BridgeConfig struct {
	Token      string `json:"token"`
	Port       int    `json:"port"`
	DefaultCwd string `json:"default_cwd"`
	DefaultMod string `json:"default_model"`
}

func main() {
	portFlag := flag.Int("port", 0, "HTTP listen port (default 8787 or saved config)")
	hostFlag := flag.String("host", "0.0.0.0", "HTTP listen bind host")
	tokenFlag := flag.String("token", "", "Override bearer auth token")
	brainDirFlag := flag.String("brain-dir", "", "Override Antigravity brain directory (default ~/.gemini/antigravity/brain)")
	agyBinFlag := flag.String("agy", "agy", "Path to agy CLI executable")
	defaultCwdFlag := flag.String("cwd", "", "Default working directory for new conversations")
	publicURLFlag := flag.String("public-url", "", "Public HTTPS URL for QR pairing (e.g. https://agy.example.com)")
	tunnelFlag := flag.Bool("tunnel", false, "Start a Cloudflare Quick Tunnel (requires cloudflared)")
	regenToken := flag.Bool("regen-token", false, "Regenerate bearer auth token and exit")
	flag.Parse()

	cfg, cfgPath, err := loadOrCreateConfig(*regenToken)
	if err != nil {
		log.Fatalf("failed to load config: %v", err)
	}
	if *regenToken {
		fmt.Printf("Regenerated token in %s\nNew token: %s\n", cfgPath, cfg.Token)
		return
	}

	if *portFlag > 0 {
		cfg.Port = *portFlag
	}
	if cfg.Port <= 0 {
		cfg.Port = 8787
	}
	if *tokenFlag != "" {
		cfg.Token = *tokenFlag
	}
	if *defaultCwdFlag != "" {
		cfg.DefaultCwd = *defaultCwdFlag
	}
	if cfg.DefaultCwd == "" {
		if home, err := os.UserHomeDir(); err == nil {
			cfg.DefaultCwd = home
		}
	}

	brainDir := *brainDirFlag
	if brainDir == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			log.Fatalf("cannot determine home directory: %v", err)
		}
		brainDir = filepath.Join(home, ".gemini", "antigravity", "brain")
	}

	srv := NewBridgeServer(ServerOptions{
		BrainDir:   brainDir,
		AgyBinary:  *agyBinFlag,
		Token:      cfg.Token,
		DefaultCwd: cfg.DefaultCwd,
		Version:    "1.0.0",
	})
	if *publicURLFlag != "" {
		srv.SetPublicURL(strings.TrimRight(strings.TrimSpace(*publicURLFlag), "/"))
	}

	addr := fmt.Sprintf("%s:%d", *hostFlag, cfg.Port)
	httpServer := &http.Server{
		Addr:              addr,
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 15 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	lanIP := detectLANIP()
	localURL := fmt.Sprintf("http://127.0.0.1:%d", cfg.Port)
	lanURL := fmt.Sprintf("http://%s:%d", lanIP, cfg.Port)

	var tunnelCancel context.CancelFunc
	if *tunnelFlag {
		var tCtx context.Context
		tCtx, tunnelCancel = context.WithCancel(ctx)
		go func() {
			pubURL, err := startCloudflaredTunnel(tCtx, localURL)
			if err != nil {
				log.Printf("[tunnel] %v", err)
				return
			}
			srv.SetPublicURL(pubURL)
			pairLink := buildPairingLink(pubURL, cfg.Token, hostnameLabel())
			fmt.Println()
			fmt.Println("================================================================")
			fmt.Printf("  PUBLIC TUNNEL READY: %s\n", pubURL)
			fmt.Printf("  PAIRING LINK:        %s\n", pairLink)
			fmt.Printf("  QR PAGE (open on PC): %s/pair\n", localURL)
			fmt.Println("================================================================")
			fmt.Println()
		}()
	}

	pairLAN := buildPairingLink(lanURL, cfg.Token, hostnameLabel())
	fmt.Println("================================================================")
	fmt.Println("  AgyBridge Server v1.0.0")
	fmt.Printf("  Listen:        http://%s\n", addr)
	fmt.Printf("  LAN URL:       %s\n", lanURL)
	fmt.Printf("  Brain Dir:     %s\n", brainDir)
	fmt.Printf("  Config File:   %s\n", cfgPath)
	fmt.Printf("  Bearer Token:  %s\n", cfg.Token)
	fmt.Printf("  LAN Pair Link: %s\n", pairLAN)
	fmt.Printf("  QR Pairing UI: %s/pair\n", localURL)
	fmt.Println("================================================================")

	go func() {
		<-ctx.Done()
		if tunnelCancel != nil {
			tunnelCancel()
		}
		srv.Shutdown()
		shutCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = httpServer.Shutdown(shutCtx)
	}()

	if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("server error: %v", err)
	}
}

func loadOrCreateConfig(forceRegen bool) (BridgeConfig, string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return BridgeConfig{}, "", err
	}
	dir := filepath.Join(home, ".agy-bridge")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return BridgeConfig{}, "", err
	}
	cfgPath := filepath.Join(dir, "config.json")

	var cfg BridgeConfig
	if !forceRegen {
		if raw, err := os.ReadFile(cfgPath); err == nil {
			if json.Unmarshal(raw, &cfg) == nil && len(cfg.Token) >= 24 {
				return cfg, cfgPath, nil
			}
		}
	}

	tok, err := generateToken(32)
	if err != nil {
		return BridgeConfig{}, "", err
	}
	cfg.Token = tok
	if cfg.Port == 0 {
		cfg.Port = 8787
	}
	if cfg.DefaultCwd == "" {
		cfg.DefaultCwd = home
	}

	raw, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return BridgeConfig{}, "", err
	}
	if err := os.WriteFile(cfgPath, raw, 0o600); err != nil {
		return BridgeConfig{}, "", err
	}
	return cfg, cfgPath, nil
}

func generateToken(nBytes int) (string, error) {
	b := make([]byte, nBytes)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}

func detectLANIP() string {
	conn, err := net.Dial("udp", "8.8.8.8:80")
	if err == nil {
		defer conn.Close()
		if udpAddr, ok := conn.LocalAddr().(*net.UDPAddr); ok && udpAddr.IP != nil {
			return udpAddr.IP.String()
		}
	}
	ifaces, err := net.Interfaces()
	if err != nil {
		return "127.0.0.1"
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, a := range addrs {
			if ipnet, ok := a.(*net.IPNet); ok {
				if ip4 := ipnet.IP.To4(); ip4 != nil {
					return ip4.String()
				}
			}
		}
	}
	return "127.0.0.1"
}

func hostnameLabel() string {
	h, err := os.Hostname()
	if err != nil || strings.TrimSpace(h) == "" {
		return runtime.GOOS + "-pc"
	}
	return h
}

func buildPairingLink(baseURL, token, name string) string {
	q := url.Values{}
	q.Set("url", baseURL)
	q.Set("token", token)
	q.Set("name", name)
	return "agybridge://pair?" + q.Encode()
}

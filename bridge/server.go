package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"fmt"
	"html/template"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type ServerOptions struct {
	BrainDir     string
	AgyBinary    string
	Token        string
	DefaultCwd   string
	Version      string
	StatePath    string
	SettingsPath string
}

type BridgeServer struct {
	opts ServerOptions

	mu        sync.RWMutex
	publicURL string

	stateMu sync.RWMutex

	modelsMu      sync.Mutex
	modelsCache   []ModelInfo
	modelsCacheAt time.Time

	quotaMu      sync.Mutex
	quotaCache   *QuotaResponse
	quotaCacheAt time.Time

	runsMu     sync.Mutex
	activeRuns map[string]*activeRun
}

func NewBridgeServer(opts ServerOptions) *BridgeServer {
	if opts.AgyBinary == "" {
		opts.AgyBinary = "agy"
	}
	if opts.Version == "" {
		opts.Version = "1.0.0"
	}
	return &BridgeServer{
		opts:       opts,
		activeRuns: make(map[string]*activeRun),
	}
}

func (s *BridgeServer) SetPublicURL(u string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.publicURL = u
}

func (s *BridgeServer) PublicURL() string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.publicURL
}

func (s *BridgeServer) Shutdown() {
	s.runsMu.Lock()
	defer s.runsMu.Unlock()
	for _, r := range s.activeRuns {
		r.Cancel()
	}
}

func (s *BridgeServer) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/pair", s.handlePairPage)
	mux.HandleFunc("/api/v1/health", s.requireAuth(s.handleHealth))
	mux.HandleFunc("/api/v1/models", s.requireAuth(s.handleModels))
	mux.HandleFunc("/api/v1/quota", s.requireAuth(s.handleQuota))
	mux.HandleFunc("/api/v1/settings", s.requireAuth(s.handleSettings))
	mux.HandleFunc("/api/v1/customizations", s.requireAuth(s.handleCustomizations))
	mux.HandleFunc("/api/v1/skills/content", s.requireAuth(s.handleSkillContent))
	mux.HandleFunc("/api/v1/rules/global", s.requireAuth(s.handleGlobalRules))
	mux.HandleFunc("/api/v1/mcp/", s.requireAuth(s.handleMCPSubroutes))
	mux.HandleFunc("/api/v1/plugins/", s.requireAuth(s.handlePluginSubroutes))
	mux.HandleFunc("/api/v1/search", s.requireAuth(s.handleSearch))
	mux.HandleFunc("/api/v1/fs/list", s.requireAuth(s.handleWorkspaceListFiles))
	mux.HandleFunc("/api/v1/fs/file", s.requireAuth(s.handleWorkspaceReadFile))
	mux.HandleFunc("/api/v1/workspace", s.requireAuth(s.handleWorkspace))
	mux.HandleFunc("/api/v1/projects", s.requireAuth(s.handleProjects))
	mux.HandleFunc("/api/v1/projects/", s.requireAuth(s.handleProjectSubroutes))
	mux.HandleFunc("/api/v1/conversations", s.requireAuth(s.handleConversations))
	mux.HandleFunc("/api/v1/conversations/", s.requireAuth(s.handleConversationSubroutes))
	mux.HandleFunc("/api/v1/uploads", s.requireAuth(s.handleGlobalUpload))
	mux.HandleFunc("/api/v1/chat/stream", s.requireAuth(s.handleChatStream))
	mux.HandleFunc("/api/v1/runs/", s.requireAuth(s.handleRunSubroutes))
	return withSecurityHeaders(mux)
}

func withSecurityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		next.ServeHTTP(w, r)
	})
}

func (s *BridgeServer) requireAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		auth := strings.TrimSpace(r.Header.Get("Authorization"))
		const prefix = "Bearer "
		if !strings.HasPrefix(auth, prefix) {
			writeJSONError(w, http.StatusUnauthorized, "missing bearer token")
			return
		}
		provided := strings.TrimSpace(auth[len(prefix):])
		if subtle.ConstantTimeCompare([]byte(provided), []byte(s.opts.Token)) != 1 {
			writeJSONError(w, http.StatusUnauthorized, "invalid bearer token")
			return
		}
		next(w, r)
	}
}

func (s *BridgeServer) handleHealth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	_, agyErr := exec.LookPath(s.opts.AgyBinary)
	writeJSON(w, http.StatusOK, map[string]any{
		"status":        "ok",
		"version":       s.opts.Version,
		"hostname":      hostnameLabel(),
		"agy_available": agyErr == nil,
		"default_cwd":   s.opts.DefaultCwd,
		"public_url":    s.PublicURL(),
		"server_time":   time.Now().UTC().Format(time.RFC3339),
	})
}

func (s *BridgeServer) handleModels(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	models, err := s.listModels(r.Context())
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"models": models})
}

func (s *BridgeServer) handleQuota(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	force := r.URL.Query().Get("refresh") == "1" || r.URL.Query().Get("refresh") == "true"
	resp, err := s.fetchQuotas(r.Context(), force)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (s *BridgeServer) handleWorkspace(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	incArchived := r.URL.Query().Get("include_archived") == "1" || r.URL.Query().Get("include_archived") == "true"
	incSubagents := r.URL.Query().Get("include_subagents") == "1" || r.URL.Query().Get("include_subagents") == "true"
	snap, err := s.loadWorkspaceSnapshot(incArchived, incSubagents)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, snap)
}

func (s *BridgeServer) handleProjects(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		incArchived := r.URL.Query().Get("include_archived") == "1" || r.URL.Query().Get("include_archived") == "true"
		snap, err := s.loadWorkspaceSnapshot(incArchived, false)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"projects": snap.Projects})

	case http.MethodPost:
		r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
		var req struct {
			Name            string   `json:"name"`
			WorkspacePaths  []string `json:"workspace_paths"`
			SourceProjectID string   `json:"source_project_id,omitempty"`
			CreateDir       bool     `json:"create_dir,omitempty"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		proj, err := s.createOrDuplicateProject(req.Name, req.WorkspacePaths, req.SourceProjectID, req.CreateDir)
		if err != nil {
			writeJSONError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusCreated, map[string]any{"project": proj})

	default:
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *BridgeServer) handleProjectSubroutes(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/v1/projects/")
	parts := strings.SplitN(rest, "/", 2)
	if len(parts) == 0 || strings.TrimSpace(parts[0]) == "" {
		writeJSONError(w, http.StatusBadRequest, "invalid project id")
		return
	}
	projectID := parts[0]

	if len(parts) == 1 || parts[1] == "" {
		if r.Method == http.MethodDelete {
			if err := s.deleteCustomProject(projectID); err != nil {
				writeJSONError(w, http.StatusBadRequest, err.Error())
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"deleted": projectID})
			return
		}
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}

	if parts[1] == "duplicate" && r.Method == http.MethodPost {
		r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
		var req struct {
			Name           string   `json:"name"`
			WorkspacePaths []string `json:"workspace_paths"`
			CreateDir      bool     `json:"create_dir,omitempty"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)

		snap, err := s.loadWorkspaceSnapshot(true, false)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		var source *ProjectSummary
		for i := range snap.Projects {
			if snap.Projects[i].ID == projectID {
				source = &snap.Projects[i]
				break
			}
		}
		if source == nil {
			writeJSONError(w, http.StatusNotFound, "source project not found")
			return
		}
		name := strings.TrimSpace(req.Name)
		if name == "" {
			name = source.Name + " (Copy)"
		}
		paths := req.WorkspacePaths
		if len(paths) == 0 {
			paths = source.WorkspacePaths
		}
		proj, err := s.createOrDuplicateProject(name, paths, source.ID, req.CreateDir)
		if err != nil {
			writeJSONError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusCreated, map[string]any{"project": proj})
		return
	}

	writeJSONError(w, http.StatusNotFound, "unknown project endpoint")
}

func (s *BridgeServer) handleConversations(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	incArchived := r.URL.Query().Get("include_archived") == "1" || r.URL.Query().Get("include_archived") == "true"
	incSubagents := r.URL.Query().Get("include_subagents") == "1" || r.URL.Query().Get("include_subagents") == "true"
	snap, err := s.loadWorkspaceSnapshot(incArchived, incSubagents)
	if err == nil && len(snap.Conversations) > 0 {
		writeJSON(w, http.StatusOK, map[string]any{"conversations": snap.Conversations})
		return
	}
	convs, err := s.listConversations(r.Context())
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"conversations": convs})
}

func (s *BridgeServer) handleConversationSubroutes(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/v1/conversations/")
	parts := strings.SplitN(rest, "/", 3)
	if len(parts) == 0 || !isValidConversationID(parts[0]) {
		writeJSONError(w, http.StatusBadRequest, "invalid conversation id")
		return
	}
	convID := parts[0]

	if len(parts) == 1 || parts[1] == "" {
		if r.Method == http.MethodDelete {
			s.handleDeleteConversation(w, r, convID)
			return
		}
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}

	switch parts[1] {
	case "messages":
		if r.Method != http.MethodGet {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		tr, err := s.readTranscript(convID)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, tr)

	case "watch":
		if r.Method != http.MethodGet {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		s.handleWatchConversation(w, r, convID)

	case "media":
		if len(parts) == 2 || parts[2] == "" {
			if r.Method != http.MethodGet {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			items := scanConversationMedia(s.resolveConversationBrainDir(convID))
			if linkedID := s.getLinkedCLIConversation(convID); linkedID != "" && linkedID != convID {
				items = append(items, scanConversationMedia(s.resolveConversationBrainDir(linkedID))...)
			}
			writeJSON(w, http.StatusOK, map[string]any{"media": items})
			return
		}
		if parts[2] == "file" {
			if r.Method != http.MethodGet {
				writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
				return
			}
			relPath := r.URL.Query().Get("path")
			forceDownload := r.URL.Query().Get("download") == "1" || r.URL.Query().Get("download") == "true"
			s.serveConversationMediaFile(w, r, convID, relPath, forceDownload)
			return
		}
		writeJSONError(w, http.StatusNotFound, "unknown media endpoint")

	case "upload":
		if r.Method != http.MethodPost {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		dest := filepath.Join(s.opts.BrainDir, convID, ".user_uploaded")
		s.handleUploadToDir(w, r, dest, ".user_uploaded")

	case "meta":
		if r.Method != http.MethodPost {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 256<<10)
		var patch ConversationOverride
		if err := json.NewDecoder(r.Body).Decode(&patch); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		if err := s.updateConversationOverride(convID, patch); err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"updated": convID})

	case "subagents":
		if r.Method != http.MethodGet {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		subs, err := s.listSubagents(convID)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"subagents": subs})

	case "compact":
		if r.Method != http.MethodPost {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		msg, err := s.compactConversation(r.Context(), convID)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"compacted": convID, "output": msg})

	default:
		writeJSONError(w, http.StatusNotFound, "unknown conversation endpoint")
	}
}

func (s *BridgeServer) handleGlobalUpload(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	dest := filepath.Join(s.opts.BrainDir, "_mobile_uploads")
	s.handleUploadToDir(w, r, dest, "_mobile_uploads")
}

func (s *BridgeServer) handleDeleteConversation(w http.ResponseWriter, r *http.Request, convID string) {
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, s.opts.AgyBinary, "conversations", "clean", "--yes", convID).CombinedOutput()
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, fmt.Sprintf("clean failed: %v (%s)", err, strings.TrimSpace(string(out))))
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": convID})
}

func (s *BridgeServer) handleSettings(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		st, err := s.readAntigravitySettings()
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, st)
	case http.MethodPut, http.MethodPost:
		r.Body = http.MaxBytesReader(w, r.Body, 512<<10)
		var patch map[string]any
		if err := json.NewDecoder(r.Body).Decode(&patch); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		st, err := s.writeAntigravitySettings(patch)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, st)
	default:
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *BridgeServer) handleCustomizations(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	writeJSON(w, http.StatusOK, s.loadCustomizations(r.Context()))
}

func (s *BridgeServer) handleSkillContent(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	content, err := s.readSkillContent(r.URL.Query().Get("path"))
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"content": content})
}

func (s *BridgeServer) handleGlobalRules(w http.ResponseWriter, r *http.Request) {
	rp := s.globalRulesPath()
	if rp == "" {
		writeJSONError(w, http.StatusInternalServerError, "cannot resolve global rules path")
		return
	}
	switch r.Method {
	case http.MethodGet:
		raw, err := os.ReadFile(rp)
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]string{"content": "", "path": rp})
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"content": string(raw), "path": rp})
	case http.MethodPut, http.MethodPost:
		r.Body = http.MaxBytesReader(w, r.Body, 512<<10)
		var body struct {
			Content string `json:"content"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		if err := os.MkdirAll(filepath.Dir(rp), 0o700); err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		if err := os.WriteFile(rp, []byte(body.Content), 0o600); err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"saved": rp})
	default:
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *BridgeServer) handleMCPSubroutes(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/v1/mcp/")
	parts := strings.Split(rest, "/")
	if len(parts) == 2 && parts[1] == "toggle" && r.Method == http.MethodPost {
		var body struct {
			Enabled bool `json:"enabled"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		if err := s.toggleMCP(r.Context(), parts[0], body.Enabled); err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"name": parts[0], "enabled": body.Enabled})
		return
	}
	writeJSONError(w, http.StatusNotFound, "unknown mcp endpoint")
}

func (s *BridgeServer) handlePluginSubroutes(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/v1/plugins/")
	parts := strings.Split(rest, "/")
	if len(parts) == 2 && parts[1] == "toggle" && r.Method == http.MethodPost {
		var body struct {
			Enabled bool `json:"enabled"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
			return
		}
		if err := s.togglePlugin(r.Context(), parts[0], body.Enabled); err != nil {
			writeJSONError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"name": parts[0], "enabled": body.Enabled})
		return
	}
	writeJSONError(w, http.StatusNotFound, "unknown plugin endpoint")
}

func (s *BridgeServer) handleSearch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	q := r.URL.Query().Get("q")
	hits, err := s.searchConversationsFTS(q, 30)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"hits": hits})
}

func (s *BridgeServer) handleRunSubroutes(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/api/v1/runs/")
	parts := strings.Split(rest, "/")
	if len(parts) == 2 && parts[1] == "cancel" && r.Method == http.MethodPost {
		if s.cancelRun(parts[0]) {
			writeJSON(w, http.StatusOK, map[string]any{"canceled": parts[0]})
			return
		}
		writeJSONError(w, http.StatusNotFound, "run not found or already finished")
		return
	}
	writeJSONError(w, http.StatusNotFound, "unknown run endpoint")
}

// handlePairPage serves a localhost-only pairing screen with a QR code so tokens are never exposed over LAN/tunnels.
func (s *BridgeServer) handlePairPage(w http.ResponseWriter, r *http.Request) {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	ip := net.ParseIP(host)
	if ip == nil || !ip.IsLoopback() {
		writeJSONError(w, http.StatusForbidden, "/pair is restricted to localhost only")
		return
	}
	// Reject requests arriving through local reverse proxies/tunnels (e.g. cloudflared on 127.0.0.1).
	for _, hdr := range []string{"CF-Connecting-IP", "Cf-Ray", "X-Forwarded-For", "X-Real-IP", "True-Client-IP", "Forwarded"} {
		if strings.TrimSpace(r.Header.Get(hdr)) != "" {
			writeJSONError(w, http.StatusForbidden, "/pair is disabled over tunnels and proxies")
			return
		}
	}
	reqHost := strings.ToLower(strings.TrimSpace(r.Host))
	if reqHost != "" {
		if h, _, splitErr := net.SplitHostPort(reqHost); splitErr == nil {
			reqHost = h
		}
		if reqHost != "127.0.0.1" && reqHost != "localhost" && reqHost != "::1" && reqHost != "[::1]" {
			writeJSONError(w, http.StatusForbidden, "/pair is restricted to localhost Host header")
			return
		}
	}

	targetURL := s.PublicURL()
	if targetURL == "" {
		port := "8787"
		if _, p, err := net.SplitHostPort(r.Host); err == nil && p != "" {
			port = p
		}
		targetURL = fmt.Sprintf("http://%s:%s", detectLANIP(), port)
	}

	pairLink := buildPairingLink(targetURL, s.opts.Token, hostnameLabel())
	data := struct {
		BaseURL  string
		Token    string
		PairLink string
		Host     string
		IsTunnel bool
	}{
		BaseURL:  targetURL,
		Token:    s.opts.Token,
		PairLink: pairLink,
		Host:     hostnameLabel(),
		IsTunnel: s.PublicURL() != "",
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_ = pairPageTmpl.Execute(w, data)
}

var pairPageTmpl = template.Must(template.New("pair").Parse(`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Pair AgyMobile iOS</title>
<style>
  body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #0c0e14; color: #eef2ff; display: grid; place-items: center; min-height: 100vh; padding: 24px; box-sizing: border-box; }
  .card { max-width: 460px; width: 100%; background: #151924; border: 1px solid #262d40; border-radius: 20px; padding: 28px; box-shadow: 0 20px 50px rgba(0,0,0,.45); }
  h1 { margin: 0 0 6px; font-size: 22px; font-weight: 700; }
  p { margin: 0 0 18px; color: #9aa5c4; font-size: 14px; line-height: 1.5; }
  .badge { display: inline-block; font-size: 12px; font-weight: 600; padding: 4px 10px; border-radius: 999px; background: #1e2948; color: #8fb4ff; margin-bottom: 16px; }
  .qr-wrap { background: #ffffff; border-radius: 14px; padding: 16px; display: flex; justify-content: center; margin-bottom: 18px; }
  .field { background: #0e121b; border: 1px solid #252c3f; border-radius: 10px; padding: 10px 12px; margin-bottom: 10px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; word-break: break-all; color: #cbd5f5; }
  .label { font-size: 11px; text-transform: uppercase; letter-spacing: .06em; color: #7e8bb0; margin-bottom: 4px; display: block; }
  button { width: 100%; padding: 11px 14px; border: 0; border-radius: 10px; background: #4f7cff; color: #fff; font-weight: 600; font-size: 14px; cursor: pointer; }
  button:hover { background: #3f6cf5; }
</style>
<script src="https://cdn.jsdelivr.net/npm/qrcode-generator@1.4.4/qrcode.min.js"></script>
</head>
<body>
  <div class="card">
    <span class="badge">{{if .IsTunnel}}Cloudflare Tunnel Active{{else}}Local Network / Tailscale{{end}} · {{.Host}}</span>
    <h1>Pair AgyMobile</h1>
    <p>Open AgyMobile on your iPhone, tap <strong>Scan QR Code</strong>, and point your camera here.</p>
    <div class="qr-wrap"><div id="qr"></div></div>
    <span class="label">Server URL</span>
    <div class="field">{{.BaseURL}}</div>
    <span class="label">Bearer Token</span>
    <div class="field">{{.Token}}</div>
    <button onclick="navigator.clipboard.writeText('{{.PairLink}}'); this.textContent='Copied Pairing Link!';">Copy Pairing Link</button>
  </div>
  <script>
    if (window.qrcode) {
      var q = qrcode(0, 'M');
      q.addData({{.PairLink}});
      q.make();
      document.getElementById('qr').innerHTML = q.createSvgTag({ cellSize: 5, margin: 2 });
    }
  </script>
</body>
</html>`))

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeJSONError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

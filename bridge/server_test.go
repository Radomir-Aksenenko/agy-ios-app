package main

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBridgeSecurityAndTranscript(t *testing.T) {
	brain := t.TempDir()
	convID := "11111111-2222-3333-4444-555555555555"
	convDir := filepath.Join(brain, convID)
	logsDir := filepath.Join(convDir, ".system_generated", "logs")
	if err := os.MkdirAll(logsDir, 0o755); err != nil {
		t.Fatal(err)
	}

	// Create sample artifact + image + transcript
	if err := os.WriteFile(filepath.Join(convDir, "render.png"), []byte("\x89PNG\r\n\x1a\nfake"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(convDir, "plan.md"), []byte("# Plan\nDone."), 0o644); err != nil {
		t.Fatal(err)
	}
	transcript := strings.Join([]string{
		`{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-01T10:00:00Z","content":"Show me render.png"}`,
		`{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-01T10:00:02Z","model":"gemini-4-neon-high","thinking":"Inspecting files","input_tokens":100,"output_tokens":20,"tool_calls":[{"name":"read_file","args":{"Path":"plan.md"}}]}`,
		`{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-01T10:00:03Z","content":"# Plan\nDone."}`,
		`{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-01T10:00:05Z","model":"gemini-4-neon-high","content":"Here is render.png and plan.md"}`,
	}, "\n") + "\n"
	if err := os.WriteFile(filepath.Join(logsDir, "transcript.jsonl"), []byte(transcript), 0o644); err != nil {
		t.Fatal(err)
	}

	srv := NewBridgeServer(ServerOptions{
		BrainDir:     brain,
		Token:        "test-secret-token-1234567890",
		DefaultCwd:   brain,
		StatePath:    filepath.Join(t.TempDir(), "state.json"),
		SettingsPath: filepath.Join(t.TempDir(), "settings.json"),
	})
	h := srv.Handler()

	// 1. Auth rejection
	req := httptest.NewRequest(http.MethodGet, "/api/v1/health", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 without token, got %d", rec.Code)
	}

	// 2. /pair rejects non-loopback remote addr and proxied/tunneled loopback requests
	req = httptest.NewRequest(http.MethodGet, "/pair", nil)
	req.RemoteAddr = "192.168.1.42:50000"
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for non-loopback /pair, got %d", rec.Code)
	}

	req = httptest.NewRequest(http.MethodGet, "http://agy.example.com/pair", nil)
	req.RemoteAddr = "127.0.0.1:50000"
	req.Header.Set("CF-Connecting-IP", "203.0.113.10")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for tunneled /pair, got %d", rec.Code)
	}

	// 3. Transcript endpoint parses merged assistant turn & inline media
	req = httptest.NewRequest(http.MethodGet, "/api/v1/conversations/"+convID+"/messages", nil)
	req.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 transcript, got %d: %s", rec.Code, rec.Body.String())
	}
	var tr TranscriptResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &tr); err != nil {
		t.Fatal(err)
	}
	if len(tr.Messages) != 2 {
		t.Fatalf("expected 2 turns (user + merged assistant), got %d", len(tr.Messages))
	}
	if len(tr.Messages[1].ToolCalls) != 1 || tr.Messages[1].ToolCalls[0].Output != "# Plan\nDone." {
		t.Fatalf("unexpected tool calls: %+v", tr.Messages[1].ToolCalls)
	}
	if len(tr.Messages[1].MediaRefs) < 2 {
		t.Fatalf("expected inline media refs for render.png and plan.md, got %+v", tr.Messages[1].MediaRefs)
	}

	// 4. Path traversal & hidden file guard
	for _, bad := range []string{"../secret.txt", ".system_generated/logs/transcript.jsonl", `..\..\windows\win.ini`} {
		req = httptest.NewRequest(http.MethodGet, "/api/v1/conversations/"+convID+"/media/file?path="+bad, nil)
		req.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
		rec = httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("expected 400 for path %q, got %d", bad, rec.Code)
		}
	}

	// 5. Legitimate media download
	req = httptest.NewRequest(http.MethodGet, "/api/v1/conversations/"+convID+"/media/file?path=render.png&download=1", nil)
	req.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Header().Get("Content-Disposition"), "attachment") {
		t.Fatalf("expected 200 attachment download, got %d (%s)", rec.Code, rec.Header().Get("Content-Disposition"))
	}

	// 6. Multipart upload
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	part, err := mw.CreateFormFile("file", "../weird name (1).png")
	if err != nil {
		t.Fatal(err)
	}
	_, _ = part.Write([]byte("\x89PNG\r\n\x1a\nupload"))
	_ = mw.Close()

	req = httptest.NewRequest(http.MethodPost, "/api/v1/conversations/"+convID+"/upload", &body)
	req.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	req.Header.Set("Content-Type", mw.FormDataContentType())
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 upload, got %d: %s", rec.Code, rec.Body.String())
	}
	var up UploadResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &up); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(up.Name, "..") || !strings.HasPrefix(up.RelativePath, ".user_uploaded/") {
		t.Fatalf("unexpected upload response: %+v", up)
	}

	// 6b. Unwrapping <USER_REQUEST> / <ADDITIONAL_METADATA> and hiding <SYSTEM_MESSAGE>
	clean, sysOnly := cleanUserTranscriptText("<USER_REQUEST>\nПривет!\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: 2026-12-02.\n</ADDITIONAL_METADATA>")
	if sysOnly || clean != "Привет!" {
		t.Fatalf("expected clean 'Привет!', got %q (sysOnly=%v)", clean, sysOnly)
	}
	_, sysOnly2 := cleanUserTranscriptText("The following is a <SYSTEM_MESSAGE> not actually sent by the user. It is provided by the system as important information to pay attention to.\n<SYSTEM_MESSAGE>done</SYSTEM_MESSAGE>")
	if !sysOnly2 {
		t.Fatalf("expected system-only message to be filtered")
	}

	// 7. Create & duplicate custom project + workspace snapshot
	createBody := strings.NewReader(`{"name":"MyApp","workspace_paths":["/tmp/myapp"]}`)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/projects", createBody)
	req.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("expected 201 create project, got %d: %s", rec.Code, rec.Body.String())
	}
	var created struct {
		Project ProjectSummary `json:"project"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	if created.Project.Name != "MyApp" || !created.Project.IsCustom {
		t.Fatalf("unexpected project: %+v", created.Project)
	}

	// Duplicate that project
	dupReq := httptest.NewRequest(http.MethodPost, "/api/v1/projects/"+created.Project.ID+"/duplicate", strings.NewReader(`{"name":"MyApp v2"}`))
	dupReq.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, dupReq)
	if rec.Code != http.StatusCreated {
		t.Fatalf("expected 201 duplicate project, got %d: %s", rec.Code, rec.Body.String())
	}

	// Workspace snapshot returns projects + conversations
	wsReq := httptest.NewRequest(http.MethodGet, "/api/v1/workspace", nil)
	wsReq.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, wsReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 workspace, got %d: %s", rec.Code, rec.Body.String())
	}
	var snap WorkspaceSnapshot
	if err := json.Unmarshal(rec.Body.Bytes(), &snap); err != nil {
		t.Fatal(err)
	}
	if len(snap.Projects) < 2 || len(snap.Conversations) != 1 {
		t.Fatalf("unexpected snapshot: projects=%d convs=%d", len(snap.Projects), len(snap.Conversations))
	}

	// 8. Real settings read/write round-trip
	putReq := httptest.NewRequest(http.MethodPut, "/api/v1/settings", strings.NewReader(`{"model":"gemini-pro-orchestrator-neon","effort":"medium","toolPermission":"proceed-in-sandbox","sandbox":true}`))
	putReq.Header.Set("Authorization", "Bearer test-secret-token-1234567890")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, putReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 settings put, got %d: %s", rec.Code, rec.Body.String())
	}
	var st AntigravitySettings
	if err := json.Unmarshal(rec.Body.Bytes(), &st); err != nil {
		t.Fatal(err)
	}
	if st.Model != "gemini-pro-orchestrator-neon" || st.Effort != "medium" || !st.Sandbox {
		t.Fatalf("unexpected settings: %+v", st)
	}

	// 9. Secret redaction for MCP commands
	red := redactSecrets("npx mcp-remote https://x --header X-Goog-Api-Key: SUPER_SECRET_123")
	if strings.Contains(red, "SUPER_SECRET_123") {
		t.Fatalf("secret leaked in MCP detail: %s", red)
	}

	// 10. Quota /usage parser
	parsedQuota := parseUsageOutput("Gemini Models\tWeekly Limit Remaining\t87%\t2026-12-08T06:08:15Z\nGemini Models\tFive Hour Limit Remaining\t83%\t2026-12-02T04:10:19Z\n")
	if len(parsedQuota) != 2 || parsedQuota[0].RemainingPercent != 87 || parsedQuota[1].RemainingPercent != 83 {
		t.Fatalf("unexpected parsed quotas: %+v", parsedQuota)
	}
}

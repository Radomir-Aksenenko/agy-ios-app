package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

type ChatStreamRequest struct {
	ConversationID       string   `json:"conversation_id,omitempty"`
	ProjectID            string   `json:"project_id,omitempty"`
	WorkspacePaths       []string `json:"workspace_paths,omitempty"`
	NewProject           bool     `json:"new_project,omitempty"`
	Prompt               string   `json:"prompt"`
	Model                string   `json:"model,omitempty"`
	Agent                string   `json:"agent,omitempty"`
	Effort               string   `json:"effort,omitempty"`
	Mode                 string   `json:"mode,omitempty"`
	Cwd                  string   `json:"cwd,omitempty"`
	Sandbox              bool     `json:"sandbox,omitempty"`
	SkipPermissions      bool     `json:"skip_permissions,omitempty"`
	DisableSlashCommands bool     `json:"disable_slash_commands,omitempty"`
	PrintTimeout         string   `json:"print_timeout,omitempty"`
	AttachmentPaths      []string `json:"attachment_paths,omitempty"`
}

type activeRun struct {
	RunID          string
	ConversationID string
	Cancel         context.CancelFunc
	StartedAt      time.Time
}

// SSEEvent is the unified event envelope sent to iOS clients over Server-Sent Events.
type SSEEvent struct {
	Type           string          `json:"type"` // run_started | init | delta | thinking | tool | result | error | done
	RunID          string          `json:"run_id,omitempty"`
	ConversationID string          `json:"conversation_id,omitempty"`
	StepIndex      int             `json:"step_index,omitempty"`
	TextDelta      string          `json:"text_delta,omitempty"`
	Tool           *ToolCallRecord `json:"tool,omitempty"`
	Response       string          `json:"response,omitempty"`
	Status         string          `json:"status,omitempty"`
	Error          string          `json:"error,omitempty"`
	Usage          *UsageRecord    `json:"usage,omitempty"`
	DurationSec    float64         `json:"duration_seconds,omitempty"`
}

func (s *BridgeServer) isRunActiveForConversation(convID string) bool {
	s.runsMu.Lock()
	defer s.runsMu.Unlock()
	for _, r := range s.activeRuns {
		if r.ConversationID == convID {
			return true
		}
	}
	return false
}

func (s *BridgeServer) registerRun(runID, convID string, cancel context.CancelFunc) {
	s.runsMu.Lock()
	defer s.runsMu.Unlock()
	s.activeRuns[runID] = &activeRun{
		RunID:          runID,
		ConversationID: convID,
		Cancel:         cancel,
		StartedAt:      time.Now(),
	}
}

func (s *BridgeServer) updateRunConversationID(runID, convID string) {
	s.runsMu.Lock()
	defer s.runsMu.Unlock()
	if r, ok := s.activeRuns[runID]; ok && convID != "" {
		r.ConversationID = convID
	}
}

func (s *BridgeServer) unregisterRun(runID string) {
	s.runsMu.Lock()
	defer s.runsMu.Unlock()
	delete(s.activeRuns, runID)
}

func (s *BridgeServer) cancelRun(runID string) bool {
	s.runsMu.Lock()
	r, ok := s.activeRuns[runID]
	s.runsMu.Unlock()
	if !ok {
		return false
	}
	r.Cancel()
	return true
}

func (s *BridgeServer) handleChatStream(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 2<<20)
	var req ChatStreamRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	req.Prompt = strings.TrimSpace(req.Prompt)
	if req.Prompt == "" && len(req.AttachmentPaths) == 0 {
		writeJSONError(w, http.StatusBadRequest, "prompt cannot be empty")
		return
	}
	if req.ConversationID != "" && !isValidConversationID(req.ConversationID) {
		writeJSONError(w, http.StatusBadRequest, "invalid conversation_id")
		return
	}

	flusher, ok := w.(http.Flusher)
	if !ok {
		writeJSONError(w, http.StatusInternalServerError, "streaming unsupported")
		return
	}

	promptText := req.Prompt
	var validAttachments []string
	for _, p := range req.AttachmentPaths {
		if abs, err := s.validateUploadedAttachmentPath(p); err == nil {
			validAttachments = append(validAttachments, filepath.ToSlash(abs))
		}
	}
	if len(validAttachments) > 0 || !strings.HasPrefix(promptText, "/") {
		var b strings.Builder
		b.WriteString("<USER_REQUEST>\n")
		b.WriteString(promptText)
		b.WriteString("\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: ")
		b.WriteString(time.Now().Format(time.RFC3339))
		b.WriteString(".\n")
		if len(validAttachments) > 0 {
			b.WriteString(fmt.Sprintf("\nThe user has uploaded %d file(s):\n", len(validAttachments)))
			for _, vp := range validAttachments {
				b.WriteString("- ")
				b.WriteString(vp)
				b.WriteByte('\n')
			}
			b.WriteString("Inspect any uploaded images or files with read_file as needed.\n")
		}
		b.WriteString("</ADDITIONAL_METADATA>")
		promptText = b.String()
	}

	// Determine whether target conversation lives in agy CLI store or Desktop-only store.
	desktopParentToLink := ""
	targetCLIConvID := ""
	if req.ConversationID != "" {
		if s.conversationExistsInCLI(req.ConversationID) {
			targetCLIConvID = req.ConversationID
		} else if linked := s.getLinkedCLIConversation(req.ConversationID); linked != "" && s.conversationExistsInCLI(linked) {
			desktopParentToLink = req.ConversationID
			targetCLIConvID = linked
		} else {
			// Desktop-only conversation: seed a seamless CLI continuation in the same project/workspace with recent context.
			desktopParentToLink = req.ConversationID
			if ctxSummary := s.buildContinuationContext(req.ConversationID); ctxSummary != "" {
				promptText = ctxSummary + "\n\n" + promptText
			}
		}
	}

	args := []string{"-p", promptText, "--output-format", "stream-json"}
	customProjectID := ""
	effectiveWorkspaces := append([]string(nil), req.WorkspacePaths...)

	if targetCLIConvID != "" {
		args = append(args, "--conversation", targetCLIConvID)
	} else if req.ProjectID != "" && req.ProjectID != "outside-of-project" {
		if strings.HasPrefix(req.ProjectID, "custom-") {
			customProjectID = req.ProjectID
			s.stateMu.RLock()
			st := s.loadLocalStateLocked()
			cp, exists := st.CustomProjects[req.ProjectID]
			s.stateMu.RUnlock()
			if exists {
				if len(effectiveWorkspaces) == 0 {
					effectiveWorkspaces = append(effectiveWorkspaces, cp.WorkspacePaths...)
				}
				if cp.AntigravityProjectID != "" {
					args = append(args, "--project", cp.AntigravityProjectID)
				} else {
					args = append(args, "--new-project")
				}
			} else {
				args = append(args, "--new-project")
			}
		} else {
			args = append(args, "--project", req.ProjectID)
		}
	} else if req.NewProject {
		args = append(args, "--new-project")
	}

	if req.Model != "" && req.Model != "default" {
		args = append(args, "--model", req.Model)
	}
	if req.Agent != "" && req.Agent != "default" {
		args = append(args, "--agent", req.Agent)
	}
	if req.Effort != "" && req.Effort != "default" {
		args = append(args, "--effort", req.Effort)
	}
	// Only pass --mode for explicitly supported CLI modes (auto triggers a warning on some accounts).
	if req.Mode == "accept-edits" || req.Mode == "plan" {
		args = append(args, "--mode", req.Mode)
	}
	if req.Sandbox {
		args = append(args, "--sandbox")
	}
	if req.SkipPermissions {
		args = append(args, "--dangerously-skip-permissions")
	}
	if req.DisableSlashCommands {
		args = append(args, "--disable-slash-commands")
	}
	if req.PrintTimeout != "" && req.PrintTimeout != "0s" {
		args = append(args, "--print-timeout", req.PrintTimeout)
	}

	runCtx, cancel := context.WithCancel(r.Context())
	defer cancel()

	runID, _ := generateToken(8)
	s.registerRun(runID, req.ConversationID, cancel)
	defer s.unregisterRun(runID)

	cwd := strings.TrimSpace(req.Cwd)
	if cwd == "" && len(effectiveWorkspaces) > 0 {
		cwd = effectiveWorkspaces[0]
	}
	if cwd == "" {
		cwd = s.opts.DefaultCwd
	}
	for idx, ws := range effectiveWorkspaces {
		if idx == 0 && ws == cwd {
			continue
		}
		if fi, err := os.Stat(ws); err == nil && fi.IsDir() {
			args = append(args, "--add-dir", ws)
		}
	}

	cmd := exec.CommandContext(runCtx, s.opts.AgyBinary, args...)
	if cwd != "" {
		if fi, err := os.Stat(cwd); err == nil && fi.IsDir() {
			cmd.Dir = cwd
		}
	}

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "failed to attach stdout")
		return
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "failed to attach stderr")
		return
	}

	if err := cmd.Start(); err != nil {
		writeJSONError(w, http.StatusInternalServerError, "failed to launch agy: "+err.Error())
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)

	writeSSE := func(ev SSEEvent) {
		b, err := json.Marshal(ev)
		if err != nil {
			return
		}
		_, _ = fmt.Fprintf(w, "data: %s\n\n", b)
		flusher.Flush()
	}

	writeSSE(SSEEvent{
		Type:           "run_started",
		RunID:          runID,
		ConversationID: req.ConversationID,
	})

	stderrDone := make(chan string, 1)
	go func() {
		raw, _ := io.ReadAll(io.LimitReader(stderr, 32*1024))
		stderrDone <- strings.TrimSpace(string(raw))
	}()

	// Periodic SSE heartbeat keeps Cloudflare/proxies/iOS connections alive during long tool calls.
	hbStop := make(chan struct{})
	go func() {
		t := time.NewTicker(15 * time.Second)
		defer t.Stop()
		for {
			select {
			case <-t.C:
				_, _ = fmt.Fprint(w, ": ping\n\n")
				flusher.Flush()
			case <-hbStop:
				return
			case <-runCtx.Done():
				return
			}
		}
	}()

	scanner := bufio.NewScanner(stdout)
	scanner.Buffer(make([]byte, 0, 128*1024), 8*1024*1024)
	var lastConvID = req.ConversationID
	sawResult := false

	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		var raw map[string]json.RawMessage
		if json.Unmarshal([]byte(line), &raw) != nil {
			continue
		}
		var evName string
		_ = json.Unmarshal(raw["event"], &evName)

		switch evName {
		case "init":
			writeSSE(SSEEvent{
				Type:           "init",
				RunID:          runID,
				ConversationID: lastConvID,
			})

		case "step_update":
			var su struct {
				ConversationID string  `json:"conversation_id"`
				StepIndex      int     `json:"step_index"`
				State          string  `json:"state"`
				StepType       string  `json:"step_type"`
				ToolName       string  `json:"tool_name"`
				TextDelta      string  `json:"text_delta"`
				DurationSec    float64 `json:"duration_seconds"`
				ToolInfo       *struct {
					Name       string          `json:"name"`
					Parameters json.RawMessage `json:"parameters"`
					Output     string          `json:"output"`
					Error      *struct {
						Type    string `json:"type"`
						Message string `json:"message"`
					} `json:"error"`
				} `json:"tool_info"`
				Usage *UsageRecord `json:"usage"`
			}
			if json.Unmarshal(raw["step_update"], &su) != nil {
				continue
			}
			if su.ConversationID != "" && su.ConversationID != lastConvID {
				lastConvID = su.ConversationID
				s.updateRunConversationID(runID, lastConvID)
			}
			if su.TextDelta != "" {
				writeSSE(SSEEvent{
					Type:           "delta",
					RunID:          runID,
					ConversationID: lastConvID,
					StepIndex:      su.StepIndex,
					TextDelta:      su.TextDelta,
				})
			}
			if su.StepType == "tool" || su.ToolName != "" || su.ToolInfo != nil {
				tName := su.ToolName
				var argsJSON, summary, output, errMsg string
				if su.ToolInfo != nil {
					if su.ToolInfo.Name != "" {
						tName = su.ToolInfo.Name
					}
					argsJSON = compactJSON(su.ToolInfo.Parameters, 600)
					summary = summarizeToolArgs(tName, su.ToolInfo.Parameters)
					output = truncateStr(strings.TrimSpace(su.ToolInfo.Output), 1200)
					if su.ToolInfo.Error != nil {
						errMsg = truncateStr(su.ToolInfo.Error.Message, 400)
					}
				}
				status := "running"
				if su.State == "DONE" {
					status = "done"
					if errMsg != "" {
						status = "error"
					}
				}
				writeSSE(SSEEvent{
					Type:           "tool",
					RunID:          runID,
					ConversationID: lastConvID,
					StepIndex:      su.StepIndex,
					Status:         fmt.Sprintf("Running %s...", tName),
					Tool: &ToolCallRecord{
						ID:       fmt.Sprintf("live-%d", su.StepIndex),
						Name:     tName,
						Summary:  summary,
						ArgsJSON: argsJSON,
						Output:   output,
						Error:    errMsg,
						Status:   status,
					},
				})
			} else if su.State == "ACTIVE" && su.TextDelta == "" {
				statusMsg := "Working..."
				if su.StepType == "agent_response" {
					statusMsg = "Thinking..."
				}
				writeSSE(SSEEvent{
					Type:           "status",
					RunID:          runID,
					ConversationID: lastConvID,
					StepIndex:      su.StepIndex,
					Status:         statusMsg,
				})
			}

		case "result":
			var res struct {
				ConversationID string       `json:"conversation_id"`
				Status         string       `json:"status"`
				Response       string       `json:"response"`
				Error          string       `json:"error"`
				DurationSec    float64      `json:"duration_seconds"`
				Usage          *UsageRecord `json:"usage"`
			}
			if json.Unmarshal(raw["result"], &res) == nil {
				sawResult = true
				if res.ConversationID != "" {
					lastConvID = res.ConversationID
					s.updateRunConversationID(runID, lastConvID)
				}
				writeSSE(SSEEvent{
					Type:           "result",
					RunID:          runID,
					ConversationID: lastConvID,
					Status:         res.Status,
					Response:       res.Response,
					Error:          res.Error,
					DurationSec:    res.DurationSec,
					Usage:          res.Usage,
				})
			}
		}
	}

	close(hbStop)
	waitErr := cmd.Wait()
	errText := <-stderrDone

	if !sawResult && waitErr != nil {
		msg := errText
		if msg == "" {
			msg = waitErr.Error()
		}
		if runCtx.Err() != nil {
			writeSSE(SSEEvent{
				Type:           "result",
				RunID:          runID,
				ConversationID: lastConvID,
				Status:         "CANCELED",
				Error:          "Canceled",
			})
		} else {
			writeSSE(SSEEvent{
				Type:           "error",
				RunID:          runID,
				ConversationID: lastConvID,
				Error:          msg,
			})
		}
	}

	if desktopParentToLink != "" && lastConvID != "" && lastConvID != desktopParentToLink {
		s.setLinkedCLIConversation(desktopParentToLink, lastConvID)
	}
	if customProjectID != "" && lastConvID != "" {
		cpID := customProjectID
		_ = s.updateConversationOverride(lastConvID, ConversationOverride{Project: &cpID})
	}

	reportedConvID := lastConvID
	if desktopParentToLink != "" {
		reportedConvID = desktopParentToLink
	}
	writeSSE(SSEEvent{
		Type:           "done",
		RunID:          runID,
		ConversationID: reportedConvID,
	})
}

// buildContinuationContext builds a compact recent-history summary when replying from mobile to a Desktop-only chat.
func (s *BridgeServer) buildContinuationContext(desktopConvID string) string {
	tr, err := s.readSingleBrainTranscript(desktopConvID, s.resolveConversationBrainDir(desktopConvID))
	if err != nil || tr == nil || len(tr.Messages) == 0 {
		return ""
	}
	start := len(tr.Messages) - 8
	if start < 0 {
		start = 0
	}
	var b strings.Builder
	b.WriteString("<PRIOR_CONVERSATION_CONTEXT>\nContinuing desktop conversation ")
	b.WriteString(desktopConvID)
	b.WriteString(". Recent turns:\n")
	for _, m := range tr.Messages[start:] {
		b.WriteString(strings.ToUpper(m.Role))
		b.WriteString(": ")
		b.WriteString(truncateStr(strings.TrimSpace(m.Content), 500))
		b.WriteByte('\n')
	}
	b.WriteString("</PRIOR_CONVERSATION_CONTEXT>")
	return b.String()
}

// validateUploadedAttachmentPath only permits files inside the bridge's brain uploads folders.
func (s *BridgeServer) validateUploadedAttachmentPath(raw string) (string, error) {
	// Allow attachments inside either Desktop brain or CLI brain directories.
	for _, root := range []string{s.opts.BrainDir, s.cliBrainDir()} {
		absBrain, err := filepath.Abs(root)
		if err != nil {
			continue
		}
		absTarget, err := filepath.Abs(raw)
		if err != nil {
			continue
		}
		rel, err := filepath.Rel(absBrain, absTarget)
		if err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
			if _, serr := os.Stat(absTarget); serr == nil {
				return absTarget, nil
			}
		}
	}
	return "", fmt.Errorf("attachment outside brain directory")
}

// handleWatchConversation tails transcript.jsonl mtime/size and notifies the iOS client when desktop Antigravity updates a chat.
func (s *BridgeServer) handleWatchConversation(w http.ResponseWriter, r *http.Request, convID string) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeJSONError(w, http.StatusInternalServerError, "streaming unsupported")
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)
	// Flush immediately so proxies/Cloudflare and iOS URLSession.bytes don't stall waiting for the first byte.
	_, _ = fmt.Fprint(w, "data: {\"type\":\"connected\"}\n\n")
	flusher.Flush()

	tp := filepath.Join(s.opts.BrainDir, convID, ".system_generated", "logs", "transcript.jsonl")
	var lastSize int64 = -1
	var lastMod time.Time
	lastRunning := s.isConversationRunningInDB(convID) || s.isRunActiveForConversation(convID)

	if fi, err := os.Stat(tp); err == nil {
		lastSize = fi.Size()
		lastMod = fi.ModTime()
	}

	ticker := time.NewTicker(600 * time.Millisecond)
	defer ticker.Stop()
	hb := time.NewTicker(15 * time.Second)
	defer hb.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-hb.C:
			_, _ = fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		case <-ticker.C:
			changed := false
			if fi, err := os.Stat(tp); err == nil {
				if fi.Size() != lastSize || !fi.ModTime().Equal(lastMod) {
					lastSize = fi.Size()
					lastMod = fi.ModTime()
					changed = true
				}
			}
			nowRunning := s.isConversationRunningInDB(convID) || s.isRunActiveForConversation(convID)
			if nowRunning != lastRunning {
				lastRunning = nowRunning
				changed = true
			}
			if changed {
				payload, _ := json.Marshal(map[string]any{
					"type":            "transcript_updated",
					"conversation_id": convID,
					"is_running":      nowRunning,
					"updated_at":      lastMod.UTC().Format(time.RFC3339),
				})
				_, _ = fmt.Fprintf(w, "data: %s\n\n", payload)
				flusher.Flush()
			}
		}
	}
}

package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

var (
	uuidPattern          = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
	convRowRe            = regexp.MustCompile(`^([0-9a-fA-F-]{36})\s+([0-9.]+\s+[KMGTP]?B)\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s+(\S+)\s*(.*)$`)
	userRequestTagRe     = regexp.MustCompile(`(?s)<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>`)
	additionalMetaTagRe  = regexp.MustCompile(`(?s)<ADDITIONAL_METADATA>.*?</ADDITIONAL_METADATA>`)
	settingsChangeTagRe  = regexp.MustCompile(`(?s)<USER_SETTINGS_CHANGE>.*?</USER_SETTINGS_CHANGE>`)
	systemMessageTagRe   = regexp.MustCompile(`(?s)<SYSTEM_MESSAGE>.*?</SYSTEM_MESSAGE>`)
	mobileAttachFooterRe = regexp.MustCompile(`(?s)\n*\[Attached files from mobile client[^\]]*\].*$`)
)

func cleanUserTranscriptText(raw string) (display string, isSystemOnly bool) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", true
	}
	// If there is a <USER_REQUEST> wrapper, extract the real user message inside it.
	if m := userRequestTagRe.FindStringSubmatch(trimmed); len(m) == 2 {
		inner := strings.TrimSpace(m[1])
		// Strip nested metadata blocks if user pasted or forwarded an envelope.
		inner = additionalMetaTagRe.ReplaceAllString(inner, "")
		inner = settingsChangeTagRe.ReplaceAllString(inner, "")
		inner = mobileAttachFooterRe.ReplaceAllString(inner, "")
		return strings.TrimSpace(inner), false
	}
	// Hide pure internal system messages (e.g. background task completion wakeups).
	if strings.Contains(trimmed, "<SYSTEM_MESSAGE>") {
		stripped := strings.ReplaceAll(trimmed, "The following is a <SYSTEM_MESSAGE> not actually sent by the user. It is provided by the system as important information to pay attention to.", "")
		stripped = systemMessageTagRe.ReplaceAllString(stripped, "")
		stripped = strings.TrimSpace(stripped)
		if stripped == "" {
			return "", true
		}
		trimmed = stripped
	}
	cleaned := additionalMetaTagRe.ReplaceAllString(trimmed, "")
	cleaned = settingsChangeTagRe.ReplaceAllString(cleaned, "")
	cleaned = mobileAttachFooterRe.ReplaceAllString(cleaned, "")
	cleaned = strings.TrimSpace(cleaned)
	if cleaned == "" {
		return "", false
	}
	return cleaned, false
}

type ConversationSummary struct {
	ID                   string   `json:"id"`
	Title                string   `json:"title"`
	Preview              string   `json:"preview,omitempty"`
	SizeLabel            string   `json:"size_label"`
	ModifiedAt           string   `json:"modified_at"`
	ModifiedISO          string   `json:"modified_iso,omitempty"`
	Status               string   `json:"status"`
	MediaCount           int      `json:"media_count"`
	HasBrain             bool     `json:"has_brain"`
	ProjectID            string   `json:"project_id"`
	ProjectName          string   `json:"project_name"`
	WorkspacePaths       []string `json:"workspace_paths,omitempty"`
	ParentConversationID string   `json:"parent_conversation_id,omitempty"`
	IsSubagent           bool     `json:"is_subagent,omitempty"`
	Archived             bool     `json:"archived,omitempty"`
	Pinned               bool     `json:"pinned,omitempty"`
	Starred              bool     `json:"starred,omitempty"`
	GroupID              string   `json:"group_id,omitempty"`
}

type ModelInfo struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type ToolCallRecord struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Summary  string `json:"summary,omitempty"`
	ArgsJSON string `json:"args_json,omitempty"`
	Output   string `json:"output,omitempty"`
	Error    string `json:"error,omitempty"`
	Status   string `json:"status"`
}

type UsageRecord struct {
	InputTokens     int `json:"input_tokens,omitempty"`
	OutputTokens    int `json:"output_tokens,omitempty"`
	ThinkingTokens  int `json:"thinking_tokens,omitempty"`
	CacheReadTokens int `json:"cache_read_tokens,omitempty"`
	TotalTokens     int `json:"total_tokens,omitempty"`
}

type ChatMessage struct {
	ID        string           `json:"id"`
	Role      string           `json:"role"` // "user" | "assistant" | "system"
	Content   string           `json:"content"`
	Thinking  string           `json:"thinking,omitempty"`
	Model     string           `json:"model,omitempty"`
	CreatedAt string           `json:"created_at,omitempty"`
	ToolCalls []ToolCallRecord `json:"tool_calls,omitempty"`
	MediaRefs []MediaItem      `json:"media_refs,omitempty"`
	Usage     *UsageRecord     `json:"usage,omitempty"`
	StepIndex int              `json:"step_index"`
}

type TranscriptResponse struct {
	ConversationID string        `json:"conversation_id"`
	Title          string        `json:"title"`
	Messages       []ChatMessage `json:"messages"`
	Media          []MediaItem   `json:"media"`
	TotalSteps     int           `json:"total_steps"`
	UpdatedAt      string        `json:"updated_at,omitempty"`
	IsRunning      bool          `json:"is_running"`
	WorkingStatus  string        `json:"working_status,omitempty"`
}

func isValidConversationID(id string) bool {
	return uuidPattern.MatchString(id)
}

func (s *BridgeServer) listModels(ctx context.Context) ([]ModelInfo, error) {
	s.modelsMu.Lock()
	if len(s.modelsCache) > 0 && time.Since(s.modelsCacheAt) < 5*time.Minute {
		cached := make([]ModelInfo, len(s.modelsCache))
		copy(cached, s.modelsCache)
		s.modelsMu.Unlock()
		return cached, nil
	}
	s.modelsMu.Unlock()

	runCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "models").CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("agy models failed: %w (%s)", err, strings.TrimSpace(string(out)))
	}

	var models []ModelInfo
	scanner := bufio.NewScanner(strings.NewReader(string(out)))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "Fetching ") {
			continue
		}
		parts := strings.SplitN(line, "\t", 2)
		if len(parts) == 2 {
			models = append(models, ModelInfo{
				ID:   strings.TrimSpace(parts[0]),
				Name: strings.TrimSpace(parts[1]),
			})
		}
	}

	if len(models) > 0 {
		s.modelsMu.Lock()
		s.modelsCache = models
		s.modelsCacheAt = time.Now()
		s.modelsMu.Unlock()
	}
	return models, nil
}

func (s *BridgeServer) listConversations(ctx context.Context) ([]ConversationSummary, error) {
	runCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()

	cmd := exec.CommandContext(runCtx, s.opts.AgyBinary, "conversations", "list", "--sort", "age", "--limit", "0")
	out, err := cmd.CombinedOutput()

	byID := make(map[string]ConversationSummary)
	if err == nil {
		scanner := bufio.NewScanner(strings.NewReader(string(out)))
		for scanner.Scan() {
			line := strings.TrimSpace(scanner.Text())
			m := convRowRe.FindStringSubmatch(line)
			if len(m) != 6 {
				continue
			}
			id := m[1]
			title := strings.TrimSpace(m[5])
			if title == "" || title == "(untitled)" {
				title = "Untitled Conversation"
			}
			byID[id] = ConversationSummary{
				ID:         id,
				SizeLabel:  strings.TrimSpace(m[2]),
				ModifiedAt: strings.TrimSpace(m[3]),
				Status:     strings.TrimSpace(m[4]),
				Title:      title,
			}
		}
	}

	// Merge / enrich from brain directory so newly created or media-rich chats show accurate counts and timestamps.
	if entries, rerr := os.ReadDir(s.opts.BrainDir); rerr == nil {
		for _, ent := range entries {
			if !ent.IsDir() || !isValidConversationID(ent.Name()) {
				continue
			}
			id := ent.Name()
			dir := filepath.Join(s.opts.BrainDir, id)
			conv, exists := byID[id]
			if !exists {
				info, _ := ent.Info()
				mod := ""
				if info != nil {
					mod = info.ModTime().Format("2006-01-02 15:04")
				}
				conv = ConversationSummary{
					ID:         id,
					Title:      "Untitled Conversation",
					SizeLabel:  "",
					ModifiedAt: mod,
					Status:     "idle",
				}
			}
			conv.HasBrain = true
			conv.MediaCount = countConversationMedia(dir)
			if conv.Title == "Untitled Conversation" {
				if inferred := inferTitleFromTranscript(dir); inferred != "" {
					conv.Title = inferred
				}
			}
			if s.isRunActiveForConversation(id) {
				conv.Status = "running"
			}
			byID[id] = conv
		}
	}

	list := make([]ConversationSummary, 0, len(byID))
	for _, c := range byID {
		if s.isRunActiveForConversation(c.ID) {
			c.Status = "running"
		}
		list = append(list, c)
	}

	sort.Slice(list, func(i, j int) bool {
		// Running conversations surface first, then newest modified_at descending.
		if (list[i].Status == "running") != (list[j].Status == "running") {
			return list[i].Status == "running"
		}
		if list[i].ModifiedAt != list[j].ModifiedAt {
			return list[i].ModifiedAt > list[j].ModifiedAt
		}
		return list[i].ID > list[j].ID
	})
	return list, nil
}

type rawTranscriptEntry struct {
	StepIndex       int               `json:"step_index"`
	Source          string            `json:"source"`
	Type            string            `json:"type"`
	Status          string            `json:"status"`
	CreatedAt       string            `json:"created_at"`
	Content         string            `json:"content"`
	Thinking        string            `json:"thinking"`
	Model           string            `json:"model"`
	Error           string            `json:"error"`
	InputTokens     int               `json:"input_tokens"`
	OutputTokens    int               `json:"output_tokens"`
	CacheReadTokens int               `json:"cache_read_tokens"`
	TruncatedFields []string          `json:"truncated_fields"`
	ToolCalls       []rawToolCallItem `json:"tool_calls"`
}

type rawToolCallItem struct {
	Name string          `json:"name"`
	Args json.RawMessage `json:"args"`
}

func inferTitleFromTranscript(convDir string) string {
	tp := filepath.Join(convDir, ".system_generated", "logs", "transcript.jsonl")
	f, err := os.Open(tp)
	if err != nil {
		return ""
	}
	defer f.Close()

	scanner := bufio.NewScanner(f)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		var entry rawTranscriptEntry
		if json.Unmarshal(scanner.Bytes(), &entry) != nil {
			continue
		}
		if entry.Type == "USER_INPUT" && strings.TrimSpace(entry.Content) != "" {
			clean, sysOnly := cleanUserTranscriptText(entry.Content)
			if sysOnly || clean == "" {
				continue
			}
			line := strings.TrimSpace(strings.ReplaceAll(clean, "\n", " "))
			r := []rune(line)
			if len(r) > 72 {
				return string(r[:72]) + "..."
			}
			return line
		}
	}
	return ""
}

func (s *BridgeServer) readTranscript(convID string) (*TranscriptResponse, error) {
	convDir := s.resolveConversationBrainDir(convID)
	resp, err := s.readSingleBrainTranscript(convID, convDir)
	if err != nil {
		return nil, err
	}

	// If a Desktop conversation was continued from mobile via a linked CLI chat, merge the continuation turns seamlessly.
	if linkedID := s.getLinkedCLIConversation(convID); linkedID != "" && linkedID != convID {
		linkedDir := s.resolveConversationBrainDir(linkedID)
		if linkedResp, lerr := s.readSingleBrainTranscript(linkedID, linkedDir); lerr == nil && linkedResp != nil {
			baseStep := resp.TotalSteps
			for _, m := range linkedResp.Messages {
				m.StepIndex += baseStep
				resp.Messages = append(resp.Messages, m)
			}
			resp.Media = append(resp.Media, linkedResp.Media...)
			resp.TotalSteps += linkedResp.TotalSteps
			if linkedResp.IsRunning {
				resp.IsRunning = true
				resp.WorkingStatus = linkedResp.WorkingStatus
			}
			if linkedResp.UpdatedAt > resp.UpdatedAt {
				resp.UpdatedAt = linkedResp.UpdatedAt
			}
		}
	}
	return resp, nil
}

func (s *BridgeServer) readSingleBrainTranscript(convID, convDir string) (*TranscriptResponse, error) {
	media := scanConversationMedia(convDir)

	tp := filepath.Join(convDir, ".system_generated", "logs", "transcript.jsonl")
	fullTp := filepath.Join(convDir, ".system_generated", "logs", "transcript_full.jsonl")

	// Prefer transcript_full.jsonl if it exists and is reasonably sized (<= 40MB), else transcript.jsonl
	pathToRead := tp
	if fi, err := os.Stat(fullTp); err == nil && fi.Size() > 0 && fi.Size() <= 40*1024*1024 {
		pathToRead = fullTp
	}

	resp := &TranscriptResponse{
		ConversationID: convID,
		Messages:       []ChatMessage{},
		Media:          media,
	}

	f, err := os.Open(pathToRead)
	if err != nil {
		if os.IsNotExist(err) {
			return resp, nil
		}
		return nil, err
	}
	defer f.Close()

	if fi, err := f.Stat(); err == nil {
		resp.UpdatedAt = fi.ModTime().UTC().Format(time.RFC3339)
	}

	var entries []rawTranscriptEntry
	scanner := bufio.NewScanner(f)
	scanner.Buffer(make([]byte, 0, 128*1024), 16*1024*1024)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		var e rawTranscriptEntry
		if err := json.Unmarshal([]byte(line), &e); err != nil {
			continue
		}
		entries = append(entries, e)
	}
	resp.TotalSteps = len(entries)

	// Collapse raw transcript steps into clean conversational turns:
	// - USER_INPUT -> user message
	// - Consecutive PLANNER_RESPONSE + GENERIC (tool outputs) -> merged into one assistant turn
	messages := []ChatMessage{}
	var pendingAssistant *ChatMessage
	pendingToolIdx := 0

	flushAssistant := func() {
		if pendingAssistant == nil {
			return
		}
		if strings.TrimSpace(pendingAssistant.Content) != "" ||
			strings.TrimSpace(pendingAssistant.Thinking) != "" ||
			len(pendingAssistant.ToolCalls) > 0 {
			pendingAssistant.MediaRefs = matchMentionedMedia(pendingAssistant.Content, media)
			messages = append(messages, *pendingAssistant)
		}
		pendingAssistant = nil
		pendingToolIdx = 0
	}

	var lastFocus string
	var lastPendingToolName string
	lastStepWasUser := false

	for _, e := range entries {
		switch {
		case e.Type == "USER_INPUT" || e.Source == "USER_EXPLICIT":
			rawContent := strings.TrimSpace(e.Content)
			if rawContent == "" {
				continue
			}
			displayContent, isSystemOnly := cleanUserTranscriptText(rawContent)
			if isSystemOnly {
				continue
			}
			flushAssistant()
			lastFocus = ""
			lastPendingToolName = ""
			lastStepWasUser = true
			matchedMedia := matchMentionedMedia(rawContent, media)
			if displayContent == "" && len(matchedMedia) == 0 {
				continue
			}
			if displayContent == "" && len(matchedMedia) > 0 {
				displayContent = fmt.Sprintf("Attached %d file(s)", len(matchedMedia))
			}
			if resp.Title == "" {
				r := []rune(strings.ReplaceAll(displayContent, "\n", " "))
				if len(r) > 72 {
					resp.Title = string(r[:72]) + "..."
				} else {
					resp.Title = string(r)
				}
			}
			messages = append(messages, ChatMessage{
				ID:        fmt.Sprintf("%s-step-%d", convID, e.StepIndex),
				Role:      "user",
				Content:   displayContent,
				CreatedAt: e.CreatedAt,
				StepIndex: e.StepIndex,
				MediaRefs: matchedMedia,
			})

		case e.Type == "PLANNER_RESPONSE":
			lastStepWasUser = false
			if pendingAssistant == nil {
				pendingAssistant = &ChatMessage{
					ID:        fmt.Sprintf("%s-step-%d", convID, e.StepIndex),
					Role:      "assistant",
					Model:     e.Model,
					CreatedAt: e.CreatedAt,
					StepIndex: e.StepIndex,
				}
			}
			if e.Model != "" {
				pendingAssistant.Model = e.Model
			}
			if e.CreatedAt != "" {
				pendingAssistant.CreatedAt = e.CreatedAt
			}
			if strings.TrimSpace(e.Thinking) != "" {
				if pendingAssistant.Thinking != "" {
					pendingAssistant.Thinking += "\n\n---\n\n"
				}
				pendingAssistant.Thinking += strings.TrimSpace(e.Thinking)
			}
			if strings.TrimSpace(e.Content) != "" {
				if pendingAssistant.Content != "" {
					pendingAssistant.Content += "\n\n"
				}
				pendingAssistant.Content += strings.TrimSpace(e.Content)
			}
			for i, tc := range e.ToolCalls {
				argsStr := compactJSON(tc.Args, 600)
				summary := summarizeToolArgs(tc.Name, tc.Args)
				if tc.Name == "update_focus" && summary != "" {
					lastFocus = summary
				}
				pendingAssistant.ToolCalls = append(pendingAssistant.ToolCalls, ToolCallRecord{
					ID:       fmt.Sprintf("tc-%d-%d", e.StepIndex, i),
					Name:     tc.Name,
					Summary:  summary,
					ArgsJSON: argsStr,
					Status:   "running",
				})
				lastPendingToolName = tc.Name
			}
			if e.InputTokens > 0 || e.OutputTokens > 0 {
				if pendingAssistant.Usage == nil {
					pendingAssistant.Usage = &UsageRecord{}
				}
				pendingAssistant.Usage.InputTokens += e.InputTokens
				pendingAssistant.Usage.OutputTokens += e.OutputTokens
				pendingAssistant.Usage.CacheReadTokens += e.CacheReadTokens
				pendingAssistant.Usage.TotalTokens = pendingAssistant.Usage.InputTokens + pendingAssistant.Usage.OutputTokens
			}

		case e.Type == "GENERIC" && pendingAssistant != nil:
			lastStepWasUser = false
			// Attach tool output to the next unpopulated tool call in order.
			if pendingToolIdx < len(pendingAssistant.ToolCalls) {
				out := truncateStr(strings.TrimSpace(e.Content), 1800)
				pendingAssistant.ToolCalls[pendingToolIdx].Output = out
				if e.Status == "ERROR" || e.Error != "" {
					pendingAssistant.ToolCalls[pendingToolIdx].Status = "error"
					pendingAssistant.ToolCalls[pendingToolIdx].Error = truncateStr(e.Error, 400)
				} else {
					pendingAssistant.ToolCalls[pendingToolIdx].Status = "done"
				}
				pendingToolIdx++
			}
		}
	}

	// Determine whether this conversation is actively running right now (either via bridge or desktop app).
	hasUnfinishedTools := pendingAssistant != nil && pendingToolIdx < len(pendingAssistant.ToolCalls)
	dbRunning := s.isConversationRunningInDB(convID)
	bridgeRunning := s.isRunActiveForConversation(convID)

	recentActivity := false
	if fi, serr := os.Stat(tp); serr == nil && time.Since(fi.ModTime()) < 90*time.Second {
		recentActivity = true
	}
	isRunning := bridgeRunning || dbRunning || (recentActivity && (hasUnfinishedTools || lastStepWasUser))

	// If conversation is idle, mark any historical unmatched tool calls as done so old chats don't spin forever.
	if !isRunning && pendingAssistant != nil {
		for i := range pendingAssistant.ToolCalls {
			if pendingAssistant.ToolCalls[i].Status == "running" {
				pendingAssistant.ToolCalls[i].Status = "done"
			}
		}
	}
	flushAssistant()

	resp.Messages = messages
	resp.IsRunning = isRunning
	if isRunning {
		switch {
		case hasUnfinishedTools && lastPendingToolName != "":
			resp.WorkingStatus = fmt.Sprintf("Running %s...", lastPendingToolName)
		case lastFocus != "":
			resp.WorkingStatus = lastFocus
		default:
			resp.WorkingStatus = "Working..."
		}
	}
	return resp, nil
}

func matchMentionedMedia(text string, media []MediaItem) []MediaItem {
	if text == "" || len(media) == 0 {
		return nil
	}
	lower := strings.ToLower(strings.ReplaceAll(text, `\`, "/"))
	var matched []MediaItem
	seen := make(map[string]bool)
	for _, m := range media {
		if seen[m.RelativePath] {
			continue
		}
		relLower := strings.ToLower(m.RelativePath)
		nameLower := strings.ToLower(m.Name)
		if strings.Contains(lower, relLower) || (len(nameLower) >= 6 && strings.Contains(lower, nameLower)) {
			matched = append(matched, m)
			seen[m.RelativePath] = true
			if len(matched) >= 12 {
				break
			}
		}
	}
	return matched
}

func compactJSON(raw json.RawMessage, limit int) string {
	if len(raw) == 0 {
		return ""
	}
	var v any
	if json.Unmarshal(raw, &v) == nil {
		if b, err := json.MarshalIndent(v, "", "  "); err == nil {
			return truncateStr(string(b), limit)
		}
	}
	return truncateStr(string(raw), limit)
}

func summarizeToolArgs(name string, raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var m map[string]any
	if json.Unmarshal(raw, &m) != nil {
		return ""
	}
	for _, key := range []string{"toolSummary", "Path", "path", "CommandLine", "command", "query", "focus", "Role", "Url"} {
		if v, ok := m[key]; ok {
			if s, ok := v.(string); ok && strings.TrimSpace(s) != "" {
				return truncateStr(strings.TrimSpace(s), 90)
			}
		}
	}
	return ""
}

func truncateStr(s string, maxRunes int) string {
	r := []rune(s)
	if len(r) <= maxRunes {
		return s
	}
	return string(r[:maxRunes]) + "…"
}

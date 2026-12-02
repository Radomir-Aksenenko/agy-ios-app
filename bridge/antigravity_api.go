package main

import (
	"bufio"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

type SlashCommandInfo struct {
	Command     string `json:"command"`
	Title       string `json:"title"`
	Description string `json:"description"`
	Category    string `json:"category"` // builtin | skill
}

type SkillInfo struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Source      string `json:"source"`
	Path        string `json:"path"`
}

type MCPServerInfo struct {
	Name    string `json:"name"`
	Type    string `json:"type"`
	Enabled bool   `json:"enabled"`
	Detail  string `json:"detail"`
}

type PluginInfo struct {
	Name       string   `json:"name"`
	Enabled    bool     `json:"enabled"`
	Version    string   `json:"version,omitempty"`
	Source     string   `json:"source,omitempty"`
	Skills     []string `json:"skills,omitempty"`
	Rules      []string `json:"rules,omitempty"`
	Agents     []string `json:"agents,omitempty"`
	MCPServers []string `json:"mcpServers,omitempty"`
	Hooks      []string `json:"hooks,omitempty"`
}

type AgentInfo struct {
	Name        string `json:"name"`
	Description string `json:"description,omitempty"`
	IsBuiltIn   bool   `json:"is_builtin"`
}

type CustomizationsResponse struct {
	SlashCommands []SlashCommandInfo `json:"slash_commands"`
	Skills        []SkillInfo        `json:"skills"`
	MCPServers    []MCPServerInfo    `json:"mcp_servers"`
	Plugins       []PluginInfo       `json:"plugins"`
	Agents        []AgentInfo        `json:"agents"`
	GlobalRules   string             `json:"global_rules"`
}

type AntigravitySettings struct {
	Model                string                 `json:"model"`
	Effort               string                 `json:"effort"`
	ToolPermission       string                 `json:"toolPermission"`
	ArtifactReviewPolicy string                 `json:"artifactReviewPolicy"`
	QueuedMessages       string                 `json:"queuedMessages"`
	DisableSlashCommands bool                   `json:"disableSlashCommands"`
	Notifications        bool                   `json:"notifications"`
	Sandbox              bool                   `json:"sandbox"`
	UseG1Credits         bool                   `json:"useG1Credits"`
	ColorScheme          string                 `json:"colorScheme"`
	PickerGrouping       string                 `json:"pickerGrouping"`
	HistorySize          int                    `json:"historySize"`
	TrustedWorkspaces    []string               `json:"trustedWorkspaces"`
	PermissionAllow      []string               `json:"permissionAllow"`
	PermissionDeny       []string               `json:"permissionDeny"`
	Raw                  map[string]any         `json:"raw,omitempty"`
}

type SearchHit struct {
	ConversationID string `json:"conversation_id"`
	Title          string `json:"title"`
	ProjectName    string `json:"project_name"`
	Snippet        string `json:"snippet"`
	ModifiedAt     string `json:"modified_at"`
}

var (
	secretFlagRe   = regexp.MustCompile(`(?i)(api[-_]?key|token|secret|authorization|bearer)([=:\s]+)([^\s"']+)`)
	safeNameRe     = regexp.MustCompile(`^[a-zA-Z0-9._@:/-]+$`)
	builtinSlashes = []SlashCommandInfo{
		{Command: "/plan", Title: "Plan", Description: "Create a structured step-by-step plan before editing", Category: "builtin"},
		{Command: "/boost", Title: "Boost Deep Reasoning", Description: "Deep thinking, strategic planning, and rigorous verification", Category: "builtin"},
		{Command: "/goal", Title: "Autonomous Goal", Description: "Run a long autonomous loop until the goal is fully achieved", Category: "builtin"},
		{Command: "/teamwork", Title: "Teamwork", Description: "Coordinate multiple specialist subagents on a large task", Category: "builtin"},
		{Command: "/grill-me", Title: "Grill Me", Description: "Interactive interview to resolve design decisions", Category: "builtin"},
		{Command: "/compact", Title: "Compact Context", Description: "Summarize conversation context to free token window", Category: "builtin"},
		{Command: "/browser", Title: "Browser Control", Description: "Browse, inspect, and interact with live web apps", Category: "builtin"},
		{Command: "/schedule", Title: "Schedule / Timer", Description: "Set up a recurring cron job or delayed one-shot timer", Category: "builtin"},
		{Command: "/automation", Title: "Automation", Description: "Design a scheduled background automation task", Category: "builtin"},
		{Command: "/learn", Title: "Learn Rule", Description: "Persist a preference or setup correction for future chats", Category: "builtin"},
		{Command: "/plugin", Title: "Plugins", Description: "Manage Antigravity plugins and marketplace integrations", Category: "builtin"},
		{Command: "/agy-customizations", Title: "Customizations", Description: "Manage skills, rules, hooks, plugins, and MCP servers", Category: "builtin"},
		{Command: "/antigravity-guide", Title: "Antigravity Guide", Description: "Reference and help for Antigravity features and CLI", Category: "builtin"},
	}
)

func (s *BridgeServer) cliSettingsPath() string {
	if s.opts.SettingsPath != "" {
		return s.opts.SettingsPath
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return filepath.Join(os.TempDir(), "settings.json")
	}
	return filepath.Join(home, ".gemini", "antigravity-cli", "settings.json")
}

func (s *BridgeServer) globalRulesPath() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return filepath.Join(home, ".gemini", "GEMINI.md")
}

func (s *BridgeServer) readAntigravitySettings() (*AntigravitySettings, error) {
	p := s.cliSettingsPath()
	rawMap := make(map[string]any)
	if data, err := os.ReadFile(p); err == nil && len(data) > 0 {
		_ = json.Unmarshal(data, &rawMap)
	}

	out := &AntigravitySettings{
		Model:                getStr(rawMap, "model", ""),
		Effort:               getStr(rawMap, "effort", ""),
		ToolPermission:       getStr(rawMap, "toolPermission", "request-review"),
		ArtifactReviewPolicy: getStr(rawMap, "artifactReviewPolicy", "asks-for-review"),
		QueuedMessages:       getStr(rawMap, "queuedMessages", "queue"),
		DisableSlashCommands: getBool(rawMap, "disableSlashCommands", false),
		Notifications:        getBool(rawMap, "notifications", false),
		Sandbox:              getBool(rawMap, "sandbox", false),
		UseG1Credits:         getBool(rawMap, "useG1Credits", false),
		ColorScheme:          getStr(rawMap, "colorScheme", "dark"),
		PickerGrouping:       getStr(rawMap, "pickerGrouping", "none"),
		HistorySize:          getInt(rawMap, "historySize", 2000),
		TrustedWorkspaces:    getStrSlice(rawMap, "trustedWorkspaces"),
		PermissionAllow:      []string{},
		PermissionDeny:       []string{},
		Raw:                  rawMap,
	}
	if perms, ok := rawMap["permissions"].(map[string]any); ok {
		out.PermissionAllow = getStrSlice(perms, "allow")
		out.PermissionDeny = getStrSlice(perms, "deny")
	}
	return out, nil
}

func (s *BridgeServer) writeAntigravitySettings(patch map[string]any) (*AntigravitySettings, error) {
	p := s.cliSettingsPath()
	if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
		return nil, err
	}

	rawMap := make(map[string]any)
	if data, err := os.ReadFile(p); err == nil && len(data) > 0 {
		_ = json.Unmarshal(data, &rawMap)
	}

	allowedKeys := map[string]bool{
		"model":                true,
		"effort":               true,
		"toolPermission":       true,
		"artifactReviewPolicy": true,
		"queuedMessages":       true,
		"disableSlashCommands": true,
		"notifications":        true,
		"sandbox":              true,
		"useG1Credits":         true,
		"colorScheme":          true,
		"pickerGrouping":       true,
		"historySize":          true,
		"trustedWorkspaces":    true,
	}

	for k, v := range patch {
		if allowedKeys[k] {
			rawMap[k] = v
		}
	}

	if allowRaw, ok := patch["permissionAllow"]; ok {
		perms, _ := rawMap["permissions"].(map[string]any)
		if perms == nil {
			perms = make(map[string]any)
		}
		perms["allow"] = allowRaw
		rawMap["permissions"] = perms
	}
	if denyRaw, ok := patch["permissionDeny"]; ok {
		perms, _ := rawMap["permissions"].(map[string]any)
		if perms == nil {
			perms = make(map[string]any)
		}
		perms["deny"] = denyRaw
		rawMap["permissions"] = perms
	}

	encoded, err := json.MarshalIndent(rawMap, "", "  ")
	if err != nil {
		return nil, err
	}
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, encoded, 0o600); err != nil {
		return nil, err
	}
	if err := os.Rename(tmp, p); err != nil {
		_ = os.Remove(tmp)
		if err2 := os.WriteFile(p, encoded, 0o600); err2 != nil {
			return nil, err2
		}
	}
	return s.readAntigravitySettings()
}

func (s *BridgeServer) loadCustomizations(ctx context.Context) *CustomizationsResponse {
	skills := s.discoverSkills()
	slashes := make([]SlashCommandInfo, 0, len(builtinSlashes)+len(skills))
	slashes = append(slashes, builtinSlashes...)
	seenCmd := make(map[string]bool)
	for _, b := range builtinSlashes {
		seenCmd[b.Command] = true
	}
	for _, sk := range skills {
		cmd := "/" + sk.Name
		if !seenCmd[cmd] {
			seenCmd[cmd] = true
			slashes = append(slashes, SlashCommandInfo{
				Command:     cmd,
				Title:       sk.Name,
				Description: truncateStr(sk.Description, 100),
				Category:    "skill",
			})
		}
	}

	rulesText := ""
	if rp := s.globalRulesPath(); rp != "" {
		if b, err := os.ReadFile(rp); err == nil {
			rulesText = string(b)
		}
	}

	return &CustomizationsResponse{
		SlashCommands: slashes,
		Skills:        skills,
		MCPServers:    s.listMCPServers(ctx),
		Plugins:       s.listPlugins(ctx),
		Agents:        s.listAgents(ctx),
		GlobalRules:   rulesText,
	}
}

func (s *BridgeServer) skillRoots() []struct{ label, dir string } {
	home, err := os.UserHomeDir()
	if err != nil {
		return nil
	}
	return []struct{ label, dir string }{
		{"user", filepath.Join(home, ".gemini", "antigravity", "skills")},
		{"config", filepath.Join(home, ".gemini", "config", "skills")},
		{"agents", filepath.Join(home, ".agents", "skills")},
		{"builtin", filepath.Join(home, ".gemini", "antigravity", "builtin", "skills")},
	}
}

func (s *BridgeServer) discoverSkills() []SkillInfo {
	out := []SkillInfo{}
	seen := make(map[string]bool)
	for _, root := range s.skillRoots() {
		entries, err := os.ReadDir(root.dir)
		if err != nil {
			continue
		}
		for _, ent := range entries {
			if !ent.IsDir() {
				continue
			}
			skillFile := filepath.Join(root.dir, ent.Name(), "SKILL.md")
			raw, err := os.ReadFile(skillFile)
			if err != nil {
				continue
			}
			name, desc := parseSkillFrontmatter(string(raw), ent.Name())
			if seen[name] {
				continue
			}
			seen[name] = true
			out = append(out, SkillInfo{
				Name:        name,
				Description: desc,
				Source:      root.label,
				Path:        skillFile,
			})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

func parseSkillFrontmatter(content, fallbackName string) (string, string) {
	name := fallbackName
	desc := ""
	if !strings.HasPrefix(content, "---") {
		return name, desc
	}
	end := strings.Index(content[3:], "\n---")
	if end < 0 {
		return name, desc
	}
	fm := content[3 : 3+end]
	scanner := bufio.NewScanner(strings.NewReader(fm))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if strings.HasPrefix(line, "name:") {
			v := strings.Trim(strings.TrimSpace(strings.TrimPrefix(line, "name:")), `"'`)
			if v != "" {
				name = v
			}
		} else if strings.HasPrefix(line, "description:") {
			v := strings.Trim(strings.TrimSpace(strings.TrimPrefix(line, "description:")), `"'`)
			if v != "" && v != ">" && v != ">-" && v != "|" {
				desc = v
			}
		} else if desc == "" && len(line) > 0 && !strings.Contains(line, ":") {
			desc = line
		}
	}
	return name, desc
}

func (s *BridgeServer) readSkillContent(targetPath string) (string, error) {
	absTarget, err := filepath.Abs(targetPath)
	if err != nil {
		return "", errors.New("invalid skill path")
	}
	allowed := false
	for _, root := range s.skillRoots() {
		absRoot, err := filepath.Abs(root.dir)
		if err != nil {
			continue
		}
		rel, err := filepath.Rel(absRoot, absTarget)
		if err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
			allowed = true
			break
		}
	}
	if !allowed {
		return "", errors.New("path outside allowed skills directories")
	}
	raw, err := os.ReadFile(absTarget)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}

func (s *BridgeServer) listMCPServers(ctx context.Context) []MCPServerInfo {
	runCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "mcp", "list").CombinedOutput()
	if err != nil {
		return []MCPServerInfo{}
	}
	servers := []MCPServerInfo{}
	scanner := bufio.NewScanner(strings.NewReader(string(out)))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "NAME ") || strings.HasPrefix(line, "TYPE ") || strings.Contains(line, "COMMAND/URL") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 3 {
			continue
		}
		kind := fields[1]
		if kind != "stdio" && kind != "http" && kind != "sse" && kind != "streamable-http" {
			continue
		}
		status := strings.ToLower(fields[2])
		detail := ""
		if len(fields) > 3 {
			detail = redactSecrets(strings.Join(fields[3:], " "))
		}
		servers = append(servers, MCPServerInfo{
			Name:    fields[0],
			Type:    kind,
			Enabled: status == "enabled",
			Detail:  truncateStr(detail, 140),
		})
	}
	return servers
}

func redactSecrets(in string) string {
	return secretFlagRe.ReplaceAllString(in, `$1$2[REDACTED]`)
}

func (s *BridgeServer) listPlugins(ctx context.Context) []PluginInfo {
	runCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "plugin", "list", "--json").CombinedOutput()
	if err != nil {
		return []PluginInfo{}
	}
	// Strip any non-JSON leading status lines before '['
	text := string(out)
	idx := strings.IndexByte(text, '[')
	if idx < 0 {
		return []PluginInfo{}
	}
	var plugins []PluginInfo
	if err := json.Unmarshal([]byte(text[idx:]), &plugins); err != nil {
		return []PluginInfo{}
	}
	return plugins
}

func (s *BridgeServer) listAgents(ctx context.Context) []AgentInfo {
	agents := []AgentInfo{
		{Name: "default", Description: "Standard Antigravity agent (uses selected model)", IsBuiltIn: true},
	}
	runCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "agents").CombinedOutput()
	if err != nil {
		return agents
	}
	scanner := bufio.NewScanner(strings.NewReader(string(out)))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "Available") || strings.Contains(line, " ") {
			continue
		}
		agents = append(agents, AgentInfo{
			Name:      line,
			IsBuiltIn: false,
		})
	}
	return agents
}

func (s *BridgeServer) toggleMCP(ctx context.Context, name string, enable bool) error {
	if !safeNameRe.MatchString(name) {
		return errors.New("invalid MCP server name")
	}
	sub := "disable"
	if enable {
		sub = "enable"
	}
	runCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "mcp", sub, name).CombinedOutput()
	if err != nil {
		return fmt.Errorf("agy mcp %s failed: %s", sub, strings.TrimSpace(string(out)))
	}
	return nil
}

func (s *BridgeServer) togglePlugin(ctx context.Context, name string, enable bool) error {
	if !safeNameRe.MatchString(name) {
		return errors.New("invalid plugin name")
	}
	sub := "disable"
	if enable {
		sub = "enable"
	}
	runCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "plugin", sub, name).CombinedOutput()
	if err != nil {
		return fmt.Errorf("agy plugin %s failed: %s", sub, strings.TrimSpace(string(out)))
	}
	return nil
}

func (s *BridgeServer) compactConversation(ctx context.Context, convID string) (string, error) {
	runCtx, cancel := context.WithTimeout(ctx, 45*time.Second)
	defer cancel()
	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "conversations", "compact", "--yes", convID).CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("compact failed: %s", strings.TrimSpace(string(out)))
	}
	return strings.TrimSpace(string(out)), nil
}

func (s *BridgeServer) listSubagents(parentConvID string) ([]ConversationSummary, error) {
	dbPath := filepath.Join(s.antigravityRootDir(), "conversation_summaries.db")
	if _, err := os.Stat(dbPath); err != nil {
		return []ConversationSummary{}, nil
	}
	dsn := "file:" + filepath.ToSlash(dbPath) + "?mode=ro&_pragma=busy_timeout(2000)"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	defer db.Close()

	rows, err := db.Query(`
		SELECT conversation_id, title, preview, step_count, last_modified_time, status, agent_name, not_fully_idle
		FROM conversation_summaries
		WHERE parent_conversation_id = ?
		ORDER BY last_modified_time DESC
	`, parentConvID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	subs := []ConversationSummary{}
	for rows.Next() {
		var id, title, preview, modRaw, status, agentName string
		var steps int
		var notIdle bool
		if rows.Scan(&id, &title, &preview, &steps, &modRaw, &status, &agentName, &notIdle) != nil {
			continue
		}
		if strings.TrimSpace(title) == "" {
			if agentName != "" {
				title = "Subagent · " + agentName
			} else {
				title = "Subagent " + id[:8]
			}
		}
		modISO := normalizeTimestamp(modRaw)
		st := "idle"
		if notIdle || strings.Contains(strings.ToUpper(status), "RUNNING") {
			st = "running"
		}
		subs = append(subs, ConversationSummary{
			ID:                   id,
			Title:                title,
			Preview:              truncateStr(strings.TrimSpace(preview), 140),
			SizeLabel:            fmt.Sprintf("%d steps", steps),
			ModifiedAt:           formatDisplayTime(modISO),
			ModifiedISO:          modISO,
			Status:               st,
			HasBrain:             true,
			ParentConversationID: parentConvID,
			IsSubagent:           true,
		})
	}
	return subs, nil
}

func (s *BridgeServer) searchConversationsFTS(query string, limit int) ([]SearchHit, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return []SearchHit{}, nil
	}
	if limit <= 0 || limit > 60 {
		limit = 30
	}
	dbPath := filepath.Join(s.antigravityRootDir(), "conversation_summaries.db")
	if _, err := os.Stat(dbPath); err != nil {
		return []SearchHit{}, nil
	}
	dsn := "file:" + filepath.ToSlash(dbPath) + "?mode=ro&_pragma=busy_timeout(2000)"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	defer db.Close()

	// Quote query safely for FTS5 phrase/prefix matching
	safeQ := `"` + strings.ReplaceAll(query, `"`, `""`) + `"`
	rows, err := db.Query(`
		SELECT conversation_id, title, project, snippet(conversations_fts, 13, '[', ']', '...', 18), last_modified_time
		FROM conversations_fts
		WHERE conversations_fts MATCH ?
		GROUP BY conversation_id
		ORDER BY last_modified_time DESC
		LIMIT ?
	`, safeQ, limit)
	if err != nil {
		return []SearchHit{}, nil
	}
	defer rows.Close()

	hits := []SearchHit{}
	for rows.Next() {
		var cid, title, proj, snip, modRaw string
		if rows.Scan(&cid, &title, &proj, &snip, &modRaw) != nil {
			continue
		}
		if strings.TrimSpace(title) == "" {
			title = "Untitled Conversation"
		}
		hits = append(hits, SearchHit{
			ConversationID: cid,
			Title:          title,
			ProjectName:    proj,
			Snippet:        strings.TrimSpace(snip),
			ModifiedAt:     formatDisplayTime(normalizeTimestamp(modRaw)),
		})
	}
	return hits, nil
}

func getStr(m map[string]any, key, def string) string {
	if v, ok := m[key].(string); ok {
		return v
	}
	return def
}

func getBool(m map[string]any, key string, def bool) bool {
	if v, ok := m[key].(bool); ok {
		return v
	}
	return def
}

func getInt(m map[string]any, key string, def int) int {
	switch v := m[key].(type) {
	case float64:
		return int(v)
	case int:
		return v
	}
	return def
}

func getStrSlice(m map[string]any, key string) []string {
	raw, ok := m[key].([]any)
	if !ok {
		return []string{}
	}
	out := make([]string, 0, len(raw))
	for _, item := range raw {
		if s, ok := item.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

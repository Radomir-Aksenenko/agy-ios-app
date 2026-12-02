package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

type ProjectSummary struct {
	ID                string   `json:"id"`
	Name              string   `json:"name"`
	WorkspacePaths    []string `json:"workspace_paths"`
	ConversationCount int      `json:"conversation_count"`
	ArchivedCount     int      `json:"archived_count"`
	RunningCount      int      `json:"running_count"`
	MediaCount        int      `json:"media_count"`
	LastModifiedAt    string   `json:"last_modified_at"`
	IsCustom          bool     `json:"is_custom"`
	SourceProjectID   string   `json:"source_project_id,omitempty"`
}

type CustomProject struct {
	ID                   string   `json:"id"`
	Name                 string   `json:"name"`
	WorkspacePaths       []string `json:"workspace_paths"`
	SourceProjectID      string   `json:"source_project_id,omitempty"`
	AntigravityProjectID string   `json:"antigravity_project_id,omitempty"`
	CreatedAt            string   `json:"created_at"`
}

type ConversationOverride struct {
	Title    *string `json:"title,omitempty"`
	Pinned   *bool   `json:"pinned,omitempty"`
	Archived *bool   `json:"archived,omitempty"`
	Project  *string `json:"project_id,omitempty"`
}

type BridgeLocalState struct {
	CustomProjects        map[string]CustomProject        `json:"custom_projects"`
	Overrides             map[string]ConversationOverride `json:"overrides"`
	LinkedCLIConversations map[string]string              `json:"linked_cli_conversations"`
}

type WorkspaceSnapshot struct {
	Projects      []ProjectSummary      `json:"projects"`
	Conversations []ConversationSummary `json:"conversations"`
}

type annotationInfo struct {
	Title    string
	Archived bool
	Pinned   bool
	Starred  bool
}

var (
	pbTitleRe    = regexp.MustCompile(`title:\s*"((?:\\.|[^"\\])*)"`)
	pbArchivedRe = regexp.MustCompile(`archived:\s*true`)
	pbPinnedRe   = regexp.MustCompile(`pinned:\s*true`)
	pbStarredRe  = regexp.MustCompile(`starred:\s*true`)
)

func (s *BridgeServer) antigravityRootDir() string {
	// BrainDir is typically ~/.gemini/antigravity/brain -> parent is ~/.gemini/antigravity
	return filepath.Dir(s.opts.BrainDir)
}

func (s *BridgeServer) cliRootDir() string {
	// Companion Antigravity CLI data directory (~/.gemini/antigravity-cli)
	return filepath.Join(filepath.Dir(s.antigravityRootDir()), "antigravity-cli")
}

func (s *BridgeServer) cliBrainDir() string {
	return filepath.Join(s.cliRootDir(), "brain")
}

// resolveConversationBrainDir finds where a conversation's brain folder lives (Desktop or CLI).
func (s *BridgeServer) resolveConversationBrainDir(convID string) string {
	primary := filepath.Join(s.opts.BrainDir, convID)
	if fi, err := os.Stat(primary); err == nil && fi.IsDir() {
		return primary
	}
	cliDir := filepath.Join(s.cliBrainDir(), convID)
	if fi, err := os.Stat(cliDir); err == nil && fi.IsDir() {
		return cliDir
	}
	return primary
}

func (s *BridgeServer) conversationExistsInCLI(convID string) bool {
	convDir := filepath.Join(s.cliRootDir(), "conversations")
	for _, ext := range []string{".db", ".pb"} {
		if _, err := os.Stat(filepath.Join(convDir, convID+ext)); err == nil {
			return true
		}
	}
	return false
}

func (s *BridgeServer) getLinkedCLIConversation(desktopConvID string) string {
	s.stateMu.RLock()
	defer s.stateMu.RUnlock()
	st := s.loadLocalStateLocked()
	return st.LinkedCLIConversations[desktopConvID]
}

func (s *BridgeServer) setLinkedCLIConversation(desktopConvID, cliConvID string) {
	if desktopConvID == "" || cliConvID == "" || desktopConvID == cliConvID {
		return
	}
	s.stateMu.Lock()
	defer s.stateMu.Unlock()
	st := s.loadLocalStateLocked()
	st.LinkedCLIConversations[desktopConvID] = cliConvID
	_ = s.saveLocalStateLocked(st)
}

func (s *BridgeServer) bridgeStatePath() string {
	if s.opts.StatePath != "" {
		return s.opts.StatePath
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return filepath.Join(os.TempDir(), "agy-bridge-state.json")
	}
	dir := filepath.Join(home, ".agy-bridge")
	_ = os.MkdirAll(dir, 0o700)
	return filepath.Join(dir, "state.json")
}

func (s *BridgeServer) loadLocalStateLocked() BridgeLocalState {
	st := BridgeLocalState{
		CustomProjects:         make(map[string]CustomProject),
		Overrides:              make(map[string]ConversationOverride),
		LinkedCLIConversations: make(map[string]string),
	}
	raw, err := os.ReadFile(s.bridgeStatePath())
	if err != nil {
		return st
	}
	_ = json.Unmarshal(raw, &st)
	if st.CustomProjects == nil {
		st.CustomProjects = make(map[string]CustomProject)
	}
	if st.Overrides == nil {
		st.Overrides = make(map[string]ConversationOverride)
	}
	if st.LinkedCLIConversations == nil {
		st.LinkedCLIConversations = make(map[string]string)
	}
	return st
}

func (s *BridgeServer) saveLocalStateLocked(st BridgeLocalState) error {
	p := s.bridgeStatePath()
	if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(st, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(p, raw, 0o600)
}

func loadAnnotationsDir(agyRoot string) map[string]annotationInfo {
	out := make(map[string]annotationInfo)
	annDir := filepath.Join(agyRoot, "annotations")
	entries, err := os.ReadDir(annDir)
	if err != nil {
		return out
	}
	for _, ent := range entries {
		if ent.IsDir() || !strings.HasSuffix(ent.Name(), ".pbtxt") {
			continue
		}
		id := strings.TrimSuffix(ent.Name(), ".pbtxt")
		raw, err := os.ReadFile(filepath.Join(annDir, ent.Name()))
		if err != nil {
			continue
		}
		txt := string(raw)
		var info annotationInfo
		if m := pbTitleRe.FindStringSubmatch(txt); len(m) == 2 {
			if unq, uerr := strconv.Unquote(`"` + m[1] + `"`); uerr == nil {
				info.Title = unq
			} else {
				info.Title = m[1]
			}
		}
		info.Archived = pbArchivedRe.MatchString(txt)
		info.Pinned = pbPinnedRe.MatchString(txt)
		info.Starred = pbStarredRe.MatchString(txt)
		out[id] = info
	}
	return out
}

func decodeWorkspaceURIs(raw string) []string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil
	}
	var uris []string
	if err := json.Unmarshal([]byte(raw), &uris); err != nil {
		return nil
	}
	var paths []string
	seen := make(map[string]bool)
	for _, u := range uris {
		p := fileURIToLocalPath(u)
		if p != "" && !seen[p] {
			seen[p] = true
			paths = append(paths, p)
		}
	}
	return paths
}

func fileURIToLocalPath(rawURI string) string {
	u, err := url.Parse(rawURI)
	if err != nil || u.Scheme != "file" {
		return rawURI
	}
	p, err := url.PathUnescape(u.Path)
	if err != nil {
		p = u.Path
	}
	// On Windows, file:///e%3A/Projects/foo parses to /e:/Projects/foo -> strip leading slash.
	if len(p) >= 3 && p[0] == '/' && p[2] == ':' {
		p = p[1:]
		if runtime.GOOS == "windows" {
			p = strings.ToUpper(p[:1]) + p[1:]
			p = filepath.FromSlash(p)
		}
	}
	return p
}

func fallbackProjectName(projectID string, workspaces []string) string {
	switch projectID {
	case "", "outside-of-project":
		return "General / Scratch"
	case "default-cli-project":
		return "CLI Workspace"
	}
	if len(workspaces) > 0 {
		base := filepath.Base(workspaces[0])
		if base != "" && base != "." && base != string(os.PathSeparator) {
			return base
		}
	}
	if len(projectID) >= 8 {
		return "Project " + projectID[:8]
	}
	return projectID
}

func (s *BridgeServer) loadWorkspaceSnapshot(includeArchived, includeSubagents bool) (*WorkspaceSnapshot, error) {
	agyRoot := s.antigravityRootDir()
	annotations := loadAnnotationsDir(agyRoot)

	s.stateMu.RLock()
	localState := s.loadLocalStateLocked()
	s.stateMu.RUnlock()

	type projAccum struct {
		summary    ProjectSummary
		workspaces map[string]bool
	}
	projMap := make(map[string]*projAccum)

	ensureProject := func(id, name string, workspaces []string, isCustom bool, sourceID string) *projAccum {
		if id == "" {
			id = "outside-of-project"
		}
		acc, ok := projMap[id]
		if !ok {
			if strings.TrimSpace(name) == "" {
				name = fallbackProjectName(id, workspaces)
			}
			acc = &projAccum{
				summary: ProjectSummary{
					ID:              id,
					Name:            name,
					WorkspacePaths:  []string{},
					IsCustom:        isCustom,
					SourceProjectID: sourceID,
				},
				workspaces: make(map[string]bool),
			}
			projMap[id] = acc
		} else {
			if name != "" && (acc.summary.Name == "" || strings.HasPrefix(acc.summary.Name, "Project ")) {
				acc.summary.Name = name
			}
		}
		for _, ws := range workspaces {
			if ws != "" && !acc.workspaces[ws] {
				acc.workspaces[ws] = true
				acc.summary.WorkspacePaths = append(acc.summary.WorkspacePaths, ws)
			}
		}
		return acc
	}

	// Seed custom/duplicated projects first so they always appear even with 0 chats.
	for _, cp := range localState.CustomProjects {
		targetID := cp.ID
		if cp.AntigravityProjectID != "" {
			targetID = cp.AntigravityProjectID
		}
		acc := ensureProject(targetID, cp.Name, cp.WorkspacePaths, true, cp.SourceProjectID)
		if acc.summary.LastModifiedAt == "" {
			acc.summary.LastModifiedAt = cp.CreatedAt
		}
	}

	var convs = []ConversationSummary{}
	seenConv := make(map[string]bool)
	// Hide CLI continuation chats that are seamlessly merged into their parent desktop conversation.
	linkedTargets := make(map[string]bool)
	for _, cliID := range localState.LinkedCLIConversations {
		linkedTargets[cliID] = true
	}

	dbRoots := []struct {
		rootDir  string
		brainDir string
	}{
		{agyRoot, s.opts.BrainDir},
	}
	cliRoot := s.cliRootDir()
	if cliRoot != agyRoot {
		if _, err := os.Stat(filepath.Join(cliRoot, "conversation_summaries.db")); err == nil {
			dbRoots = append(dbRoots, struct {
				rootDir  string
				brainDir string
			}{cliRoot, s.cliBrainDir()})
		}
	}

	for _, store := range dbRoots {
		dbPath := filepath.Join(store.rootDir, "conversation_summaries.db")
		if _, err := os.Stat(dbPath); err != nil {
			continue
		}
		dsn := "file:" + filepath.ToSlash(dbPath) + "?mode=ro&_pragma=busy_timeout(2000)"
		db, err := sql.Open("sqlite", dsn)
		if err != nil {
			continue
		}

		// Map conversation_id -> human-readable project name from FTS index
		ftsProjectNames := make(map[string]string)
		if rows, qerr := db.Query(`SELECT conversation_id, MAX(project) FROM conversations_fts WHERE project != '' GROUP BY conversation_id`); qerr == nil {
			for rows.Next() {
				var cid, pname string
				if rows.Scan(&cid, &pname) == nil && pname != "" {
					ftsProjectNames[cid] = pname
				}
			}
			rows.Close()
		}

		rows, qerr := db.Query(`
			SELECT conversation_id, title, preview, step_count, last_modified_time,
			       workspace_uris, status, project_id, parent_conversation_id,
			       nesting_depth, not_fully_idle, group_id
			FROM conversation_summaries
			ORDER BY last_modified_time DESC
		`)
		if qerr == nil {
			for rows.Next() {
				var (
					id, title, preview, modRaw, wsRaw, status, projID, parentID, groupID string
					stepCount, nestingDepth                                              int
					notIdle                                                              bool
				)
				if err := rows.Scan(&id, &title, &preview, &stepCount, &modRaw, &wsRaw, &status, &projID, &parentID, &nestingDepth, &notIdle, &groupID); err != nil {
					continue
				}
				if seenConv[id] || linkedTargets[id] {
					continue
				}
				seenConv[id] = true

				isSubagent := nestingDepth > 0 || parentID != ""
				if isSubagent && !includeSubagents {
					continue
				}

				ann := annotations[id]
				ov := localState.Overrides[id]

				resolvedTitle := strings.TrimSpace(title)
				if ann.Title != "" {
					resolvedTitle = ann.Title
				}
				if ov.Title != nil && strings.TrimSpace(*ov.Title) != "" {
					resolvedTitle = strings.TrimSpace(*ov.Title)
				}
				if resolvedTitle == "" {
					resolvedTitle = "Untitled Conversation"
				}

				archived := ann.Archived
				if ov.Archived != nil {
					archived = *ov.Archived
				}
				pinned := ann.Pinned
				if ov.Pinned != nil {
					pinned = *ov.Pinned
				}
				if ov.Project != nil && *ov.Project != "" {
					projID = *ov.Project
				}
				if projID == "" {
					projID = "outside-of-project"
				}

				workspaces := decodeWorkspaceURIs(wsRaw)
				projName := ftsProjectNames[id]
				acc := ensureProject(projID, projName, workspaces, false, "")

				modNorm := normalizeTimestamp(modRaw)
				if modNorm > acc.summary.LastModifiedAt {
					acc.summary.LastModifiedAt = modNorm
				}

				if archived {
					acc.summary.ArchivedCount++
					if !includeArchived {
						continue
					}
				} else {
					acc.summary.ConversationCount++
				}

				running := notIdle || strings.Contains(strings.ToUpper(status), "RUNNING") || s.isRunActiveForConversation(id)
				if running {
					acc.summary.RunningCount++
				}

				brainDir := filepath.Join(store.brainDir, id)
				hasBrain := false
				mediaCount := 0
				if fi, serr := os.Stat(brainDir); serr == nil && fi.IsDir() {
					hasBrain = true
					mediaCount = countConversationMedia(brainDir)
					acc.summary.MediaCount += mediaCount
				}

				convStatus := "idle"
				if running {
					convStatus = "running"
				}

				convs = append(convs, ConversationSummary{
					ID:                   id,
					Title:                resolvedTitle,
					Preview:              truncateStr(strings.TrimSpace(preview), 140),
					SizeLabel:            fmt.Sprintf("%d steps", stepCount),
					ModifiedAt:           formatDisplayTime(modNorm),
					ModifiedISO:          modNorm,
					Status:               convStatus,
					MediaCount:           mediaCount,
					HasBrain:             hasBrain,
					ProjectID:            projID,
					ProjectName:          acc.summary.Name,
					WorkspacePaths:       workspaces,
					ParentConversationID: parentID,
					IsSubagent:           isSubagent,
					Archived:             archived,
					Pinned:               pinned,
					Starred:              ann.Starred,
					GroupID:              groupID,
				})
			}
			rows.Close()
		}
		db.Close()
	}

	// Also merge any brain-only conversations (e.g., created in unit tests or before SQLite flush).
	if entries, err := os.ReadDir(s.opts.BrainDir); err == nil {
		for _, ent := range entries {
			if !ent.IsDir() || !isValidConversationID(ent.Name()) || seenConv[ent.Name()] {
				continue
			}
			id := ent.Name()
			dir := filepath.Join(s.opts.BrainDir, id)
			info, _ := ent.Info()
			modISO := time.Now().UTC().Format(time.RFC3339)
			if info != nil {
				modISO = info.ModTime().UTC().Format(time.RFC3339)
			}
			title := inferTitleFromTranscript(dir)
			if title == "" {
				title = "Untitled Conversation"
			}
			ov := localState.Overrides[id]
			projID := "outside-of-project"
			if ov.Project != nil && *ov.Project != "" {
				projID = *ov.Project
			}
			archived := ov.Archived != nil && *ov.Archived
			pinned := ov.Pinned != nil && *ov.Pinned
			if ov.Title != nil && *ov.Title != "" {
				title = *ov.Title
			}
			acc := ensureProject(projID, "", nil, false, "")
			if archived {
				acc.summary.ArchivedCount++
				if !includeArchived {
					continue
				}
			} else {
				acc.summary.ConversationCount++
			}
			mc := countConversationMedia(dir)
			acc.summary.MediaCount += mc
			if modISO > acc.summary.LastModifiedAt {
				acc.summary.LastModifiedAt = modISO
			}
			status := "idle"
			if s.isRunActiveForConversation(id) {
				status = "running"
				acc.summary.RunningCount++
			}
			convs = append(convs, ConversationSummary{
				ID:          id,
				Title:       title,
				ModifiedAt:  formatDisplayTime(modISO),
				ModifiedISO: modISO,
				Status:      status,
				MediaCount:  mc,
				HasBrain:    true,
				ProjectID:   projID,
				ProjectName: acc.summary.Name,
				Archived:    archived,
				Pinned:      pinned,
			})
		}
	}

	// Build final projects slice sorted by running -> recent activity -> conversation count.
	projects := make([]ProjectSummary, 0, len(projMap))
	for _, acc := range projMap {
		if acc.summary.ConversationCount == 0 && !acc.summary.IsCustom && !includeArchived {
			continue
		}
		projects = append(projects, acc.summary)
	}
	sort.Slice(projects, func(i, j int) bool {
		if (projects[i].RunningCount > 0) != (projects[j].RunningCount > 0) {
			return projects[i].RunningCount > 0
		}
		if projects[i].LastModifiedAt != projects[j].LastModifiedAt {
			return projects[i].LastModifiedAt > projects[j].LastModifiedAt
		}
		return projects[i].ConversationCount > projects[j].ConversationCount
	})

	sort.Slice(convs, func(i, j int) bool {
		if convs[i].Pinned != convs[j].Pinned {
			return convs[i].Pinned
		}
		if (convs[i].Status == "running") != (convs[j].Status == "running") {
			return convs[i].Status == "running"
		}
		if convs[i].ModifiedISO != convs[j].ModifiedISO {
			return convs[i].ModifiedISO > convs[j].ModifiedISO
		}
		return convs[i].ID > convs[j].ID
	})

	return &WorkspaceSnapshot{
		Projects:      projects,
		Conversations: convs,
	}, nil
}

func (s *BridgeServer) createOrDuplicateProject(name string, workspacePaths []string, sourceProjectID string, createDir bool) (*ProjectSummary, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		return nil, errors.New("project name is required")
	}

	var cleanedPaths []string
	for _, p := range workspacePaths {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		if createDir {
			if err := os.MkdirAll(p, 0o755); err != nil {
				return nil, fmt.Errorf("failed to create folder %s: %w", p, err)
			}
		}
		cleanedPaths = append(cleanedPaths, p)
	}

	tok, err := generateToken(8)
	if err != nil {
		return nil, err
	}
	id := "custom-" + tok
	now := time.Now().UTC().Format(time.RFC3339)

	cp := CustomProject{
		ID:              id,
		Name:            name,
		WorkspacePaths:  cleanedPaths,
		SourceProjectID: sourceProjectID,
		CreatedAt:       now,
	}

	s.stateMu.Lock()
	st := s.loadLocalStateLocked()
	st.CustomProjects[id] = cp
	err = s.saveLocalStateLocked(st)
	s.stateMu.Unlock()
	if err != nil {
		return nil, err
	}

	return &ProjectSummary{
		ID:              cp.ID,
		Name:            cp.Name,
		WorkspacePaths:  cp.WorkspacePaths,
		LastModifiedAt:  cp.CreatedAt,
		IsCustom:        true,
		SourceProjectID: cp.SourceProjectID,
	}, nil
}

func (s *BridgeServer) deleteCustomProject(id string) error {
	s.stateMu.Lock()
	defer s.stateMu.Unlock()
	st := s.loadLocalStateLocked()
	if _, ok := st.CustomProjects[id]; !ok {
		return errors.New("only custom/duplicated projects can be removed from bridge")
	}
	delete(st.CustomProjects, id)
	return s.saveLocalStateLocked(st)
}

func (s *BridgeServer) updateConversationOverride(convID string, patch ConversationOverride) error {
	s.stateMu.Lock()
	defer s.stateMu.Unlock()
	st := s.loadLocalStateLocked()
	cur := st.Overrides[convID]
	if patch.Title != nil {
		cur.Title = patch.Title
	}
	if patch.Pinned != nil {
		cur.Pinned = patch.Pinned
	}
	if patch.Archived != nil {
		cur.Archived = patch.Archived
	}
	if patch.Project != nil {
		cur.Project = patch.Project
	}
	st.Overrides[convID] = cur
	return s.saveLocalStateLocked(st)
}

func (s *BridgeServer) isConversationRunningInDB(convID string) bool {
	dbPath := filepath.Join(s.antigravityRootDir(), "conversation_summaries.db")
	if _, err := os.Stat(dbPath); err != nil {
		return false
	}
	dsn := "file:" + filepath.ToSlash(dbPath) + "?mode=ro&_pragma=busy_timeout(1000)"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return false
	}
	defer db.Close()
	var notIdle bool
	var status string
	if err := db.QueryRow(`SELECT not_fully_idle, status FROM conversation_summaries WHERE conversation_id = ?`, convID).Scan(&notIdle, &status); err != nil {
		return false
	}
	return notIdle || strings.Contains(strings.ToUpper(status), "RUNNING")
}

func normalizeTimestamp(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	layouts := []string{
		time.RFC3339Nano,
		time.RFC3339,
		"2006-01-02 15:04:05.999999999-07:00",
		"2006-01-02 15:04:05.999999999Z07:00",
		"2006-01-02 15:04:05-07:00",
		"2006-01-02 15:04:05",
		"2006-01-02 15:04",
	}
	for _, layout := range layouts {
		if t, err := time.Parse(layout, raw); err == nil {
			return t.UTC().Format(time.RFC3339)
		}
	}
	return raw
}

func formatDisplayTime(iso string) string {
	if t, err := time.Parse(time.RFC3339, iso); err == nil {
		return t.Local().Format("2006-01-02 15:04")
	}
	return iso
}

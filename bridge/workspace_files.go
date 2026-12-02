package main

import (
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

type WorkspaceFileEntry struct {
	Name         string `json:"name"`
	RelativePath string `json:"relative_path"`
	IsDir        bool   `json:"is_dir"`
	SizeBytes    int64  `json:"size_bytes"`
	Kind         string `json:"kind"`
	ModifiedAt   string `json:"modified_at"`
}

func (s *BridgeServer) isAllowedWorkspaceRoot(root string) (string, error) {
	root = strings.TrimSpace(root)
	if root == "" {
		return "", errors.New("workspace root required")
	}
	absRoot, err := filepath.Abs(root)
	if err != nil {
		return "", errors.New("invalid workspace path")
	}
	fi, err := os.Stat(absRoot)
	if err != nil || !fi.IsDir() {
		return "", errors.New("workspace directory not found")
	}

	// Only permit browsing directories that belong to a registered project or configured DefaultCwd.
	allowedRoots := []string{}
	if s.opts.DefaultCwd != "" {
		if a, err := filepath.Abs(s.opts.DefaultCwd); err == nil {
			allowedRoots = append(allowedRoots, a)
		}
	}
	if snap, err := s.loadWorkspaceSnapshot(true, false); err == nil {
		for _, p := range snap.Projects {
			for _, ws := range p.WorkspacePaths {
				if a, err := filepath.Abs(ws); err == nil {
					allowedRoots = append(allowedRoots, a)
				}
			}
		}
	}

	for _, allowed := range allowedRoots {
		if strings.EqualFold(absRoot, allowed) {
			return absRoot, nil
		}
		rel, err := filepath.Rel(allowed, absRoot)
		if err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
			return absRoot, nil
		}
	}
	return "", errors.New("workspace path is not in any known Antigravity project")
}

func resolveSafeWorkspacePath(absRoot, relPath string) (string, error) {
	if strings.ContainsRune(relPath, '\x00') {
		return "", errors.New("invalid path")
	}
	cleaned := filepath.Clean(filepath.FromSlash(relPath))
	if cleaned == "." || cleaned == "" {
		return absRoot, nil
	}
	if filepath.IsAbs(cleaned) || cleaned == ".." || strings.HasPrefix(cleaned, ".."+string(os.PathSeparator)) {
		return "", errors.New("path traversal rejected")
	}
	target := filepath.Join(absRoot, cleaned)
	relCheck, err := filepath.Rel(absRoot, target)
	if err != nil || relCheck == ".." || strings.HasPrefix(relCheck, ".."+string(os.PathSeparator)) {
		return "", errors.New("path escapes workspace")
	}
	if realRoot, err := filepath.EvalSymlinks(absRoot); err == nil {
		if realTarget, err := filepath.EvalSymlinks(target); err == nil {
			relReal, err := filepath.Rel(realRoot, realTarget)
			if err != nil || relReal == ".." || strings.HasPrefix(relReal, ".."+string(os.PathSeparator)) {
				return "", errors.New("symlink escapes workspace")
			}
		}
	}
	return target, nil
}

func (s *BridgeServer) handleWorkspaceListFiles(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	root, err := s.isAllowedWorkspaceRoot(r.URL.Query().Get("root"))
	if err != nil {
		writeJSONError(w, http.StatusForbidden, err.Error())
		return
	}
	relDir := r.URL.Query().Get("rel")
	target, err := resolveSafeWorkspacePath(root, relDir)
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}

	entries, err := os.ReadDir(target)
	if err != nil {
		writeJSONError(w, http.StatusNotFound, "cannot read directory")
		return
	}

	out := []WorkspaceFileEntry{}
	for _, ent := range entries {
		name := ent.Name()
		if name == ".git" || name == "node_modules" || name == ".DS_Store" {
			continue
		}
		fi, err := ent.Info()
		if err != nil {
			continue
		}
		full := filepath.Join(target, name)
		rel, err := filepath.Rel(root, full)
		if err != nil {
			continue
		}
		kind := "dir"
		if !ent.IsDir() {
			kind, _ = classifyMediaKind(filepath.Ext(name))
		}
		out = append(out, WorkspaceFileEntry{
			Name:         name,
			RelativePath: filepath.ToSlash(rel),
			IsDir:        ent.IsDir(),
			SizeBytes:    fi.Size(),
			Kind:         kind,
			ModifiedAt:   fi.ModTime().UTC().Format(time.RFC3339),
		})
	}

	sort.Slice(out, func(i, j int) bool {
		if out[i].IsDir != out[j].IsDir {
			return out[i].IsDir
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	if len(out) > 250 {
		out = out[:250]
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"root":    root,
		"rel":     filepath.ToSlash(filepath.Clean(relDir)),
		"entries": out,
	})
}

func (s *BridgeServer) handleWorkspaceReadFile(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	root, err := s.isAllowedWorkspaceRoot(r.URL.Query().Get("root"))
	if err != nil {
		writeJSONError(w, http.StatusForbidden, err.Error())
		return
	}
	relFile := r.URL.Query().Get("rel")
	target, err := resolveSafeWorkspacePath(root, relFile)
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}
	f, err := os.Open(target)
	if err != nil {
		writeJSONError(w, http.StatusNotFound, "file not found")
		return
	}
	defer f.Close()
	fi, err := f.Stat()
	if err != nil || fi.IsDir() {
		writeJSONError(w, http.StatusBadRequest, "not a file")
		return
	}
	if fi.Size() > 25<<20 {
		writeJSONError(w, http.StatusRequestEntityTooLarge, "file exceeds 25MB preview limit")
		return
	}
	_, mimeType := classifyMediaKind(filepath.Ext(fi.Name()))
	w.Header().Set("Content-Type", mimeType)
	http.ServeContent(w, r, fi.Name(), fi.ModTime(), f)
}

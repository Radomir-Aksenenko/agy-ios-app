package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const maxUploadBytes = 50 << 20 // 50 MB

type MediaItem struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	RelativePath string `json:"relative_path"`
	Kind         string `json:"kind"` // image | video | audio | markdown | pdf | code | file
	MimeType     string `json:"mime_type"`
	SizeBytes    int64  `json:"size_bytes"`
	ModifiedAt   string `json:"modified_at"`
	AbsolutePath string `json:"-"`
}

func classifyMediaKind(ext string) (kind string, mimeType string) {
	ext = strings.ToLower(ext)
	mimeType = mime.TypeByExtension(ext)
	switch ext {
	case ".png", ".jpg", ".jpeg", ".webp", ".gif", ".heic", ".heif", ".bmp", ".svg", ".ico":
		if mimeType == "" {
			mimeType = "image/" + strings.TrimPrefix(ext, ".")
		}
		return "image", mimeType
	case ".mp4", ".mov", ".m4v", ".webm", ".mkv":
		if mimeType == "" {
			mimeType = "video/mp4"
		}
		return "video", mimeType
	case ".mp3", ".wav", ".m4a", ".aac", ".ogg", ".flac":
		if mimeType == "" {
			mimeType = "audio/mpeg"
		}
		return "audio", mimeType
	case ".md", ".markdown":
		return "markdown", "text/markdown; charset=utf-8"
	case ".pdf":
		return "pdf", "application/pdf"
	case ".swift", ".go", ".py", ".js", ".ts", ".tsx", ".jsx", ".json", ".yaml", ".yml", ".toml", ".sh", ".ps1", ".html", ".css", ".sql", ".rs", ".c", ".cpp", ".h", ".txt", ".csv", ".xml":
		if mimeType == "" {
			mimeType = "text/plain; charset=utf-8"
		}
		return "code", mimeType
	default:
		if mimeType == "" {
			mimeType = "application/octet-stream"
		}
		return "file", mimeType
	}
}

func isAllowedBrainSubdir(name string) bool {
	return name == ".user_uploaded"
}

func countConversationMedia(convDir string) int {
	entries, err := os.ReadDir(convDir)
	if err != nil {
		return 0
	}
	count := 0
	for _, ent := range entries {
		name := ent.Name()
		if strings.HasPrefix(name, ".") && !isAllowedBrainSubdir(name) {
			continue
		}
		if ent.IsDir() {
			if name == ".user_uploaded" || name == "uploads" || name == "scratch" || name == "artifacts" || name == "media" {
				if sub, serr := os.ReadDir(filepath.Join(convDir, name)); serr == nil {
					for _, se := range sub {
						if !se.IsDir() && !strings.HasPrefix(se.Name(), ".") && !strings.HasSuffix(se.Name(), ".metadata.json") {
							count++
						}
					}
				}
			}
			continue
		}
		if strings.HasSuffix(name, ".metadata.json") {
			continue
		}
		count++
	}
	return count
}

func scanConversationMedia(convDir string) []MediaItem {
	items := []MediaItem{}
	info, err := os.Stat(convDir)
	if err != nil || !info.IsDir() {
		return items
	}

	_ = filepath.WalkDir(convDir, func(p string, d os.DirEntry, walkErr error) error {
		if walkErr != nil {
			return nil
		}
		name := d.Name()
		if d.IsDir() {
			if p == convDir {
				return nil
			}
			if name == ".system_generated" || (strings.HasPrefix(name, ".") && !isAllowedBrainSubdir(name)) {
				return filepath.SkipDir
			}
			return nil
		}
		// Skip internal metadata JSON sidecars
		if strings.HasSuffix(name, ".metadata.json") || strings.HasPrefix(name, ".") {
			return nil
		}
		rel, err := filepath.Rel(convDir, p)
		if err != nil {
			return nil
		}
		relSlash := filepath.ToSlash(rel)
		fi, err := d.Info()
		if err != nil || fi.Size() == 0 {
			return nil
		}
		kind, mimeType := classifyMediaKind(filepath.Ext(name))
		h := sha256.Sum256([]byte(relSlash))
		items = append(items, MediaItem{
			ID:           hex.EncodeToString(h[:8]),
			Name:         name,
			RelativePath: relSlash,
			Kind:         kind,
			MimeType:     mimeType,
			SizeBytes:    fi.Size(),
			ModifiedAt:   fi.ModTime().UTC().Format(time.RFC3339),
			AbsolutePath: p,
		})
		return nil
	})

	sort.Slice(items, func(i, j int) bool {
		if items[i].ModifiedAt != items[j].ModifiedAt {
			return items[i].ModifiedAt > items[j].ModifiedAt
		}
		return items[i].RelativePath < items[j].RelativePath
	})
	return items
}

// resolveSafeConvFile ensures relPath cannot escape baseDir via .. or symlinks.
func resolveSafeConvFile(baseDir, relPath string) (string, error) {
	if relPath == "" || strings.ContainsRune(relPath, '\x00') {
		return "", errors.New("invalid path")
	}
	cleaned := filepath.Clean(filepath.FromSlash(relPath))
	if filepath.IsAbs(cleaned) || cleaned == ".." || strings.HasPrefix(cleaned, ".."+string(os.PathSeparator)) {
		return "", errors.New("path traversal rejected")
	}
	// Block hidden/internal paths like .system_generated, while permitting .user_uploaded user attachments.
	for _, part := range strings.Split(filepath.ToSlash(cleaned), "/") {
		if strings.HasPrefix(part, ".") && !isAllowedBrainSubdir(part) {
			return "", errors.New("hidden path rejected")
		}
	}

	absBase, err := filepath.Abs(baseDir)
	if err != nil {
		return "", err
	}
	target := filepath.Join(absBase, cleaned)
	relCheck, err := filepath.Rel(absBase, target)
	if err != nil || relCheck == ".." || strings.HasPrefix(relCheck, ".."+string(os.PathSeparator)) {
		return "", errors.New("path escapes conversation directory")
	}

	// Verify resolved symlink stays within baseDir
	realBase, err := filepath.EvalSymlinks(absBase)
	if err == nil {
		realTarget, err := filepath.EvalSymlinks(target)
		if err != nil {
			return "", err
		}
		relReal, err := filepath.Rel(realBase, realTarget)
		if err != nil || relReal == ".." || strings.HasPrefix(relReal, ".."+string(os.PathSeparator)) {
			return "", errors.New("symlink escapes conversation directory")
		}
	}
	return target, nil
}

func (s *BridgeServer) serveConversationMediaFile(w http.ResponseWriter, r *http.Request, convID, relPath string, forceDownload bool) {
	convDir := s.resolveConversationBrainDir(convID)
	target, err := resolveSafeConvFile(convDir, relPath)
	if err != nil || fileMissing(target) {
		if linkedID := s.getLinkedCLIConversation(convID); linkedID != "" {
			if alt, aerr := resolveSafeConvFile(s.resolveConversationBrainDir(linkedID), relPath); aerr == nil && !fileMissing(alt) {
				target = alt
				err = nil
			}
		}
	}
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}

	f, err := os.Open(target)
	if err != nil {
		if os.IsNotExist(err) {
			writeJSONError(w, http.StatusNotFound, "file not found")
			return
		}
		writeJSONError(w, http.StatusInternalServerError, "cannot open file")
		return
	}
	defer f.Close()

	fi, err := f.Stat()
	if err != nil || fi.IsDir() {
		writeJSONError(w, http.StatusNotFound, "not a file")
		return
	}

	_, mimeType := classifyMediaKind(filepath.Ext(fi.Name()))
	w.Header().Set("Content-Type", mimeType)
	w.Header().Set("Cache-Control", "private, max-age=60")
	if forceDownload {
		safeName := strings.ReplaceAll(fi.Name(), `"`, "")
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, safeName))
	}
	http.ServeContent(w, r, fi.Name(), fi.ModTime(), f)
}

type UploadResponse struct {
	Name         string `json:"name"`
	RelativePath string `json:"relative_path"`
	AbsolutePath string `json:"absolute_path"`
	SizeBytes    int64  `json:"size_bytes"`
	Kind         string `json:"kind"`
	MimeType     string `json:"mime_type"`
}

func fileMissing(p string) bool {
	_, err := os.Stat(p)
	return os.IsNotExist(err)
}

func (s *BridgeServer) handleUploadToDir(w http.ResponseWriter, r *http.Request, destDir, relPrefix string) {
	r.Body = http.MaxBytesReader(w, r.Body, maxUploadBytes+1024*1024)
	if err := r.ParseMultipartForm(16 << 20); err != nil {
		writeJSONError(w, http.StatusBadRequest, "invalid multipart upload: "+err.Error())
		return
	}
	file, header, err := r.FormFile("file")
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, "missing 'file' field")
		return
	}
	defer file.Close()

	if err := os.MkdirAll(destDir, 0o755); err != nil {
		writeJSONError(w, http.StatusInternalServerError, "failed to create upload directory")
		return
	}

	safeName := sanitizeUploadFilename(header.Filename)
	stampedName := fmt.Sprintf("%d_%s", time.Now().UnixMilli(), safeName)
	fullPath := filepath.Join(destDir, stampedName)

	dst, err := os.OpenFile(fullPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "failed to write uploaded file")
		return
	}
	written, copyErr := io.Copy(dst, io.LimitReader(file, maxUploadBytes+1))
	closeErr := dst.Close()
	if copyErr != nil || closeErr != nil || written > maxUploadBytes {
		_ = os.Remove(fullPath)
		writeJSONError(w, http.StatusRequestEntityTooLarge, "upload failed or exceeded 50MB limit")
		return
	}

	kind, mimeType := classifyMediaKind(filepath.Ext(stampedName))
	rel := stampedName
	if relPrefix != "" {
		rel = relPrefix + "/" + stampedName
	}

	writeJSON(w, http.StatusOK, UploadResponse{
		Name:         safeName,
		RelativePath: rel,
		AbsolutePath: fullPath,
		SizeBytes:    written,
		Kind:         kind,
		MimeType:     mimeType,
	})
}

func sanitizeUploadFilename(name string) string {
	base := filepath.Base(strings.ReplaceAll(name, `\`, "/"))
	base = strings.TrimSpace(base)
	if base == "" || base == "." || base == ".." {
		return "attachment.bin"
	}
	var b strings.Builder
	for _, r := range base {
		switch {
		case (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '.' || r == '-' || r == '_':
			b.WriteRune(r)
		default:
			b.WriteRune('_')
		}
	}
	out := strings.TrimLeft(b.String(), ".")
	if out == "" {
		return "attachment.bin"
	}
	if len(out) > 100 {
		ext := filepath.Ext(out)
		out = out[:100-len(ext)] + ext
	}
	return out
}

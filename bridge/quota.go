package main

import (
	"bufio"
	"context"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

type QuotaEntry struct {
	Group            string `json:"group"`
	LimitName        string `json:"limit_name"`
	RemainingPercent int    `json:"remaining_percent"`
	ResetAt          string `json:"reset_at,omitempty"`
}

type QuotaResponse struct {
	Quotas       []QuotaEntry `json:"quotas"`
	UseG1Credits bool         `json:"use_g1_credits"`
	FetchedAt    string       `json:"fetched_at"`
	Error        string       `json:"error,omitempty"`
}

func (s *BridgeServer) fetchQuotas(ctx context.Context, forceRefresh bool) (*QuotaResponse, error) {
	s.quotaMu.Lock()
	if !forceRefresh && s.quotaCache != nil && time.Since(s.quotaCacheAt) < 60*time.Second {
		cached := *s.quotaCache
		s.quotaMu.Unlock()
		return &cached, nil
	}
	s.quotaMu.Unlock()

	runCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()

	out, err := exec.CommandContext(runCtx, s.opts.AgyBinary, "-p", "/usage", "--output-format", "text", "--print-timeout", "20s").CombinedOutput()
	entries := parseUsageOutput(string(out))

	useCredits := false
	if st, serr := s.readAntigravitySettings(); serr == nil && st != nil {
		useCredits = st.UseG1Credits
	}

	resp := &QuotaResponse{
		Quotas:       entries,
		UseG1Credits: useCredits,
		FetchedAt:    time.Now().UTC().Format(time.RFC3339),
	}
	if err != nil && len(entries) == 0 {
		resp.Error = fmt.Sprintf("quota check failed: %s", strings.TrimSpace(string(out)))
		return resp, nil
	}

	s.quotaMu.Lock()
	s.quotaCache = resp
	s.quotaCacheAt = time.Now()
	s.quotaMu.Unlock()
	return resp, nil
}

func parseUsageOutput(raw string) []QuotaEntry {
	entries := []QuotaEntry{}
	scanner := bufio.NewScanner(strings.NewReader(raw))
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		parts := strings.Split(line, "\t")
		if len(parts) < 3 {
			continue
		}
		pctStr := strings.TrimSpace(strings.TrimSuffix(strings.TrimSpace(parts[2]), "%"))
		pct, err := strconv.Atoi(pctStr)
		if err != nil {
			continue
		}
		resetAt := ""
		if len(parts) >= 4 {
			resetAt = strings.TrimSpace(parts[3])
		}
		entries = append(entries, QuotaEntry{
			Group:            strings.TrimSpace(parts[0]),
			LimitName:        strings.TrimSpace(parts[1]),
			RemainingPercent: pct,
			ResetAt:          resetAt,
		})
	}
	return entries
}

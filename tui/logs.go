package tui

import (
	"fmt"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

type logsTickMsg time.Time

func (m *LogsModel) tick() tea.Cmd {
	return tea.Tick(500*time.Millisecond, func(t time.Time) tea.Msg {
		return logsTickMsg(t)
	})
}

type LogsModel struct {
	app    *AppModel
	width  int
	height int

	jobID  string
	logs   string
	err    error
	follow bool  // auto-scroll to bottom
	scroll int   // current scroll position (line offset from top)
	lines  []string // cached split lines
}

func NewLogs(app *AppModel) *LogsModel {
	return &LogsModel{
		app:    app,
		follow: true,
	}
}

func (m *LogsModel) SetJob(jobID string) tea.Cmd {
	m.jobID = jobID
	m.logs = ""
	m.lines = nil
	m.scroll = 0
	m.follow = true
	return m.Load()
}

func (m *LogsModel) Load() tea.Cmd {
	if m.jobID == "" {
		return nil
	}
	return func() tea.Msg {
		resp, err := m.app.client.GetJobLogs(m.jobID)
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf("%s", resp.Error)}
		}
		return logsLoadedMsg{logs: resp.Data.(string)}
	}
}

type logsLoadedMsg struct {
	logs string
}

func (m *LogsModel) Init() tea.Cmd { return m.tick() }

func (m *LogsModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case logsLoadedMsg:
		m.logs = msg.logs
		m.lines = strings.Split(m.logs, "\n")
		m.err = nil
		// Auto-scroll to bottom in follow mode
		if m.follow {
			maxScroll := len(m.lines) - m.visibleLines()
			if maxScroll < 0 {
				maxScroll = 0
			}
			m.scroll = maxScroll
		}
	case errMsg:
		m.err = msg.err
	case logsTickMsg:
		if m.app.activeView == ViewLogs {
			return m, tea.Batch(m.Load(), m.tick())
		}
		return m, m.tick()
	case tea.KeyMsg:
		switch msg.String() {
		case "r":
			return m, m.Load()
		case "f":
			m.follow = !m.follow
			if m.follow {
				maxScroll := len(m.lines) - m.visibleLines()
				if maxScroll < 0 {
					maxScroll = 0
				}
				m.scroll = maxScroll
			}
		case "up", "k":
			m.follow = false
			if m.scroll > 0 {
				m.scroll--
			}
		case "down", "j":
			maxScroll := len(m.lines) - m.visibleLines()
			if maxScroll < 0 {
				maxScroll = 0
			}
			if m.scroll < maxScroll {
				m.scroll++
			}
		case "pgup":
			m.follow = false
			m.scroll -= m.visibleLines()
			if m.scroll < 0 {
				m.scroll = 0
			}
		case "pgdown":
			maxScroll := len(m.lines) - m.visibleLines()
			if maxScroll < 0 {
				maxScroll = 0
			}
			m.scroll += m.visibleLines()
			if m.scroll > maxScroll {
				m.scroll = maxScroll
			}
		case "home", "g":
			m.follow = false
			m.scroll = 0
		case "end", "G":
			m.follow = true
			maxScroll := len(m.lines) - m.visibleLines()
			if maxScroll < 0 {
				maxScroll = 0
			}
			m.scroll = maxScroll
		}
	}
	return m, nil
}

func (m *LogsModel) visibleLines() int {
	v := m.height - 10
	if v < 5 {
		v = 5
	}
	return v
}

func (m *LogsModel) View() tea.View {
	// Title bar with job info
	titleText := "📋 Logs"
	if m.jobID != "" {
		shortID := m.jobID
		if len(shortID) > 8 {
			shortID = shortID[:8]
		}
		titleText = fmt.Sprintf("📋 Logs: %s", shortID)
	}
	title := m.app.styles.Title.Render(titleText)

	if m.err != nil {
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", m.app.styles.ErrorMsg.Render("Error: "+m.err.Error())))
	}

	if m.jobID == "" {
		emptyMsg := m.app.styles.Subtitle.Render("\n  No job selected.\n\n  Start a job from Plugins (→) or select one from Jobs.")
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, emptyMsg))
	}

	// Status bar
	var statusParts []string

	// Follow indicator
	if m.follow {
		statusParts = append(statusParts,
			lipgloss.NewStyle().Foreground(m.app.styles.Theme.Success).Bold(true).Render("● FOLLOW"))
	} else {
		statusParts = append(statusParts,
			lipgloss.NewStyle().Foreground(m.app.styles.Theme.Muted).Render("○ PAUSED"))
	}

	// Line count
	statusParts = append(statusParts,
		m.app.styles.Subtitle.Render(fmt.Sprintf("Lines: %d", len(m.lines))))

	// Scroll position
	if len(m.lines) > m.visibleLines() {
		scrollPct := 0
		maxScroll := len(m.lines) - m.visibleLines()
		if maxScroll > 0 {
			scrollPct = (m.scroll * 100) / maxScroll
		}
		statusParts = append(statusParts,
			m.app.styles.Subtitle.Render(fmt.Sprintf("Pos: %d%%", scrollPct)))
	}

	statusBar := "  " + strings.Join(statusParts, "  │  ")

	// Log content with visible window
	maxLines := m.visibleLines()
	var visibleContent string

	if len(m.lines) == 0 || (len(m.lines) == 1 && m.lines[0] == "") {
		visibleContent = m.app.styles.Subtitle.Render("  Waiting for output...")
	} else {
		startLine := m.scroll
		endLine := startLine + maxLines
		if endLine > len(m.lines) {
			endLine = len(m.lines)
		}
		if startLine >= len(m.lines) {
			startLine = len(m.lines) - 1
			if startLine < 0 {
				startLine = 0
			}
		}

		visible := m.lines[startLine:endLine]
		var rendered []string
		for _, line := range visible {
			styled := m.styleLogLine(line)
			rendered = append(rendered, "  "+styled)
		}
		visibleContent = strings.Join(rendered, "\n")
	}

	// Help bar
	helpText := m.app.styles.Subtitle.Render("  ↑/↓: Scroll • f: Toggle Follow • PgUp/PgDn • Home/End • r: Reload")

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left,
		title,
		statusBar,
		"",
		visibleContent,
		"",
		helpText,
	))
}

// styleLogLine applies color highlighting based on log level markers.
func (m *LogsModel) styleLogLine(line string) string {
	// Filter out HSSH progress protocol lines
	if strings.HasPrefix(line, "##HSSH_PROGRESS:") {
		return ""
	}

	// Color based on level markers
	if strings.Contains(line, "[ERROR]") || strings.Contains(line, "ERRO") {
		return lipgloss.NewStyle().Foreground(m.app.styles.Theme.Error).Render(line)
	}
	if strings.Contains(line, "[WARN ]") || strings.Contains(line, "WARN") {
		return lipgloss.NewStyle().Foreground(m.app.styles.Theme.Warning).Render(line)
	}
	if strings.Contains(line, "[INFO ]") || strings.Contains(line, "INFO") {
		// Default — pass through with muted timestamp
		return line
	}

	// Section headers (from hssh_sdk.sh)
	if strings.Contains(line, "══════") {
		return lipgloss.NewStyle().Foreground(m.app.styles.Theme.Secondary).Bold(true).Render(line)
	}
	if strings.Contains(line, "──────") {
		return lipgloss.NewStyle().Foreground(m.app.styles.Theme.Border).Render(line)
	}

	// Success indicators
	if strings.Contains(line, "✓") || strings.Contains(line, "✔") || strings.Contains(line, "completed") {
		return lipgloss.NewStyle().Foreground(m.app.styles.Theme.Success).Render(line)
	}

	// Alert indicators
	if strings.Contains(line, "🚨") || strings.Contains(line, "✗") || strings.Contains(line, "FAILED") {
		return lipgloss.NewStyle().Foreground(m.app.styles.Theme.Error).Render(line)
	}

	return line
}

func (m *LogsModel) Resize(w, h int) {
	m.width = w
	m.height = h
}

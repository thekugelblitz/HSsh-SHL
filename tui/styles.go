package tui

import (
	"image/color"

	"charm.land/lipgloss/v2"
)

// Theme defines the color palette for the hssh TUI.
type Theme struct {
	Primary    color.Color
	Secondary  color.Color
	Success    color.Color
	Warning    color.Color
	Error      color.Color
	Muted      color.Color
	Text       color.Color
	Background color.Color
	Border     color.Color
	Accent     color.Color
}

// DefaultTheme returns the standard HostingSpell dark theme.
func DefaultTheme() Theme {
	return Theme{
		Primary:    lipgloss.Color("#7C3AED"), // Purple
		Secondary:  lipgloss.Color("#3B82F6"), // Blue
		Success:    lipgloss.Color("#10B981"), // Green
		Warning:    lipgloss.Color("#F59E0B"), // Yellow
		Error:      lipgloss.Color("#EF4444"), // Red
		Muted:      lipgloss.Color("#6B7280"), // Gray
		Text:       lipgloss.Color("#F3F4F6"), // Off-white
		Background: lipgloss.Color("#111827"), // Dark
		Border:     lipgloss.Color("#374151"), // Slate
		Accent:     lipgloss.Color("#A78BFA"), // Light purple
	}
}

// Styles holds all pre-compiled Lip Gloss styles.
type Styles struct {
	Theme Theme

	App       lipgloss.Style
	Sidebar   lipgloss.Style
	MainPanel lipgloss.Style

	Title     lipgloss.Style
	Subtitle  lipgloss.Style
	Highlight lipgloss.Style
	ErrorMsg  lipgloss.Style

	ActiveTab   lipgloss.Style
	InactiveTab lipgloss.Style

	StatusSuccess   lipgloss.Style
	StatusWarning   lipgloss.Style
	StatusError     lipgloss.Style
	StatusRunning   lipgloss.Style
	StatusPending   lipgloss.Style
	StatusPaused    lipgloss.Style
	StatusTimeout   lipgloss.Style
	StatusKilled    lipgloss.Style
	StatusCompleted lipgloss.Style

	Bordered lipgloss.Style

	// Table styles
	TableHeader    lipgloss.Style
	TableRow       lipgloss.Style
	TableRowAlt    lipgloss.Style
	TableRowActive lipgloss.Style
	TableCell      lipgloss.Style

	// Category badges
	CategoryBadge lipgloss.Style

	// Progress bar
	ProgressFilled lipgloss.Style
	ProgressEmpty  lipgloss.Style

	// Menu overlay
	MenuBox   lipgloss.Style
	MenuTitle lipgloss.Style
	MenuKey   lipgloss.Style
	MenuDesc  lipgloss.Style

	// Status bar
	StatusBar     lipgloss.Style
	StatusBarItem lipgloss.Style
}

// NewStyles creates a new stylesheet based on the given theme.
func NewStyles(t Theme) *Styles {
	s := &Styles{Theme: t}

	s.App = lipgloss.NewStyle().
		Margin(1, 2)

	s.Sidebar = lipgloss.NewStyle().
		Width(24).
		Border(lipgloss.RoundedBorder()).
		BorderForeground(t.Border).
		Padding(0, 1)

	s.MainPanel = lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(t.Border).
		Padding(1, 2)

	s.Title = lipgloss.NewStyle().
		Bold(true).
		Foreground(t.Primary)

	s.Subtitle = lipgloss.NewStyle().
		Foreground(t.Muted)

	s.Highlight = lipgloss.NewStyle().
		Foreground(t.Secondary)

	s.ErrorMsg = lipgloss.NewStyle().
		Foreground(t.Error).
		Bold(true)

	s.ActiveTab = lipgloss.NewStyle().
		Foreground(t.Primary).
		Bold(true).
		PaddingLeft(1)

	s.InactiveTab = lipgloss.NewStyle().
		Foreground(t.Muted).
		PaddingLeft(1)

	// Job state styles
	s.StatusSuccess = lipgloss.NewStyle().Foreground(t.Success)
	s.StatusWarning = lipgloss.NewStyle().Foreground(t.Warning)
	s.StatusError = lipgloss.NewStyle().Foreground(t.Error).Bold(true)
	s.StatusRunning = lipgloss.NewStyle().Foreground(t.Secondary).Bold(true)
	s.StatusPending = lipgloss.NewStyle().Foreground(t.Muted)
	s.StatusPaused = lipgloss.NewStyle().Foreground(t.Warning).Bold(true)
	s.StatusTimeout = lipgloss.NewStyle().Foreground(t.Warning)
	s.StatusKilled = lipgloss.NewStyle().Foreground(t.Error)
	s.StatusCompleted = lipgloss.NewStyle().Foreground(t.Success).Bold(true)

	s.Bordered = lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(t.Border).
		Padding(1)

	// Table styles
	s.TableHeader = lipgloss.NewStyle().
		Bold(true).
		Foreground(t.Accent).
		BorderBottom(true).
		BorderForeground(t.Border)

	s.TableRow = lipgloss.NewStyle().
		Foreground(t.Text)

	s.TableRowAlt = lipgloss.NewStyle().
		Foreground(t.Text)

	s.TableRowActive = lipgloss.NewStyle().
		Foreground(t.Primary).
		Bold(true)

	s.TableCell = lipgloss.NewStyle().
		PaddingRight(1)

	// Category badge
	s.CategoryBadge = lipgloss.NewStyle().
		Foreground(t.Background).
		Bold(true).
		PaddingLeft(1).
		PaddingRight(1)

	// Progress bar
	s.ProgressFilled = lipgloss.NewStyle().
		Foreground(t.Success)

	s.ProgressEmpty = lipgloss.NewStyle().
		Foreground(t.Border)

	// Menu overlay
	s.MenuBox = lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(t.Primary).
		Padding(1, 2)

	s.MenuTitle = lipgloss.NewStyle().
		Bold(true).
		Foreground(t.Primary)

	s.MenuKey = lipgloss.NewStyle().
		Bold(true).
		Foreground(t.Accent)

	s.MenuDesc = lipgloss.NewStyle().
		Foreground(t.Text)

	// Status bar
	s.StatusBar = lipgloss.NewStyle().
		Foreground(t.Muted)

	s.StatusBarItem = lipgloss.NewStyle().
		Foreground(t.Text).
		PaddingRight(2)

	return s
}

// StateIcon returns a colored icon for the given job state.
func (s *Styles) StateIcon(state string) string {
	switch state {
	case "running":
		return s.StatusRunning.Render("▶")
	case "queued":
		return s.StatusPending.Render("◌")
	case "starting":
		return s.StatusPending.Render("⋯")
	case "paused":
		return s.StatusPaused.Render("⏸")
	case "completed":
		return s.StatusCompleted.Render("✓")
	case "failed":
		return s.StatusError.Render("✗")
	case "cancelled":
		return s.StatusKilled.Render("⊘")
	case "timeout":
		return s.StatusTimeout.Render("⏰")
	case "killed":
		return s.StatusKilled.Render("⊘")
	case "waiting":
		return s.StatusPending.Render("⏳")
	default:
		return s.StatusPending.Render("?")
	}
}

// StateStyle returns the lipgloss style for a given job state.
func (s *Styles) StateStyle(state string) lipgloss.Style {
	switch state {
	case "running":
		return s.StatusRunning
	case "queued", "starting", "waiting":
		return s.StatusPending
	case "paused":
		return s.StatusPaused
	case "completed":
		return s.StatusCompleted
	case "failed":
		return s.StatusError
	case "cancelled", "killed":
		return s.StatusKilled
	case "timeout":
		return s.StatusTimeout
	default:
		return s.StatusPending
	}
}

// CategoryColor returns a color for a plugin category.
func (s *Styles) CategoryColor(category string) color.Color {
	switch category {
	case "maintenance":
		return s.Theme.Secondary
	case "security":
		return s.Theme.Error
	case "wordpress":
		return lipgloss.Color("#2563EB")
	case "mysql":
		return lipgloss.Color("#F97316")
	case "performance":
		return s.Theme.Success
	case "dns":
		return lipgloss.Color("#8B5CF6")
	case "filesystem":
		return lipgloss.Color("#6366F1")
	case "backups":
		return lipgloss.Color("#14B8A6")
	case "utilities":
		return s.Theme.Muted
	case "network":
		return lipgloss.Color("#EC4899")
	default:
		return s.Theme.Muted
	}
}

// RenderProgressBar creates a visual progress bar.
func (s *Styles) RenderProgressBar(percent float64, width int) string {
	if width < 3 {
		width = 3
	}
	filled := int(percent / 100 * float64(width))
	if filled > width {
		filled = width
	}
	empty := width - filled

	bar := s.ProgressFilled.Render(repeat("█", filled)) +
		s.ProgressEmpty.Render(repeat("░", empty))
	return bar
}

func repeat(s string, n int) string {
	if n <= 0 {
		return ""
	}
	result := ""
	for i := 0; i < n; i++ {
		result += s
	}
	return result
}

package tui

import (
	"image/color"

	"charm.land/lipgloss/v2"
)

// Theme defines the color palette for the hssh TUI.
type Theme struct {
	Primary   color.Color
	Secondary color.Color
	Success   color.Color
	Warning   color.Color
	Error     color.Color
	Muted     color.Color
	Text      color.Color
	Background color.Color
	Border    color.Color
}

// DefaultTheme returns the standard HostingSpell dark theme.
func DefaultTheme() Theme {
	return Theme{
		Primary:   lipgloss.Color("#7C3AED"), // Purple
		Secondary: lipgloss.Color("#3B82F6"), // Blue
		Success:   lipgloss.Color("#10B981"), // Green
		Warning:   lipgloss.Color("#F59E0B"), // Yellow
		Error:     lipgloss.Color("#EF4444"), // Red
		Muted:     lipgloss.Color("#6B7280"), // Gray
		Text:      lipgloss.Color("#F3F4F6"), // Off-white
		Background: lipgloss.Color("#111827"), // Dark
		Border:    lipgloss.Color("#374151"), // Slate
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

	StatusSuccess lipgloss.Style
	StatusWarning lipgloss.Style
	StatusError   lipgloss.Style
	StatusRunning lipgloss.Style
	StatusPending lipgloss.Style

	Bordered lipgloss.Style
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

	s.StatusSuccess = lipgloss.NewStyle().Foreground(t.Success)
	s.StatusWarning = lipgloss.NewStyle().Foreground(t.Warning)
	s.StatusError = lipgloss.NewStyle().Foreground(t.Error)
	s.StatusRunning = lipgloss.NewStyle().Foreground(t.Secondary).Bold(true)
	s.StatusPending = lipgloss.NewStyle().Foreground(t.Muted)

	s.Bordered = lipgloss.NewStyle().
		Border(lipgloss.RoundedBorder()).
		BorderForeground(t.Border).
		Padding(1)

	return s
}

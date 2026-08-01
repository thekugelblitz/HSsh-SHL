package tui

import (
	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

// SidebarModel handles the navigation menu on the left.
type SidebarModel struct {
	app      *AppModel
	items    []sidebarItem
	selected int
	width    int
	height   int
}

type sidebarItem struct {
	label string
	view  View
}

func NewSidebar(app *AppModel) *SidebarModel {
	return &SidebarModel{
		app: app,
		items: []sidebarItem{
			{"Dashboard", ViewDashboard},
			{"Jobs", ViewJobs},
			{"Plugins", ViewPlugins},
			{"Logs", ViewLogs},
		},
	}
}

func (m *SidebarModel) Init() tea.Cmd {
	return nil
}

func (m *SidebarModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.KeyMsg:
		switch msg.String() {
		case "left", "h":
			if m.selected > 0 {
				m.selected--
				return m, func() tea.Msg {
					return switchViewMsg{view: m.items[m.selected].view}
				}
			}
		case "right", "l":
			if m.selected < len(m.items)-1 {
				m.selected++
				return m, func() tea.Msg {
					return switchViewMsg{view: m.items[m.selected].view}
				}
			}
		case "1":
			m.selected = 0
			return m, func() tea.Msg { return switchViewMsg{view: m.items[0].view} }
		case "2":
			m.selected = 1
			return m, func() tea.Msg { return switchViewMsg{view: m.items[1].view} }
		case "3":
			m.selected = 2
			return m, func() tea.Msg { return switchViewMsg{view: m.items[2].view} }
		case "4":
			m.selected = 3
			return m, func() tea.Msg { return switchViewMsg{view: m.items[3].view} }
		}
	}
	return m, nil
}

func (m *SidebarModel) View() tea.View {
	s := m.app.styles.Title.Render("HostingSpell SH") + "\n\n"

	for i, item := range m.items {
		if i == m.selected {
			s += m.app.styles.ActiveTab.Render("▶ " + item.label) + "\n"
		} else {
			s += m.app.styles.InactiveTab.Render("  " + item.label) + "\n"
		}
	}

	// Push help to bottom
	padding := m.height - lipgloss.Height(s) - 5
	if padding > 0 {
		s += lipgloss.NewStyle().Height(padding).Render("")
	}
	s += "\n\n"
	s += m.app.styles.Subtitle.Render("  ←/→: Switch Tabs\n  1-4: Quick Select\n  q:   Quit")

	return tea.NewView(s)
}

func (m *SidebarModel) Resize(w, h int) {
	m.width = w
	m.height = h
}

package tui

import (
	"fmt"
	"strings"

	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

type PluginsModel struct {
	app    *AppModel
	width  int
	height int

	plugins []map[string]interface{}
	err     error
}

func NewPlugins(app *AppModel) *PluginsModel {
	return &PluginsModel{app: app}
}

func (m *PluginsModel) Load() tea.Cmd {
	return func() tea.Msg {
		resp, err := m.app.client.ListPlugins()
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf(resp.Error)}
		}
		
		plugins := []map[string]interface{}{}
		for _, p := range resp.Data.([]interface{}) {
			plugins = append(plugins, p.(map[string]interface{}))
		}
		
		return pluginsLoadedMsg{plugins}
	}
}

func (m *PluginsModel) Init() tea.Cmd { return nil }

func (m *PluginsModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case pluginsLoadedMsg:
		m.plugins = msg.plugins
		m.err = nil
	case errMsg:
		m.err = msg.err
	case tea.KeyMsg:
		if msg.String() == "r" {
			return m, m.Load()
		}
	}
	return m, nil
}

func (m *PluginsModel) View() tea.View {
	if m.err != nil {
		return tea.NewView(m.app.styles.ErrorMsg.Render("Error: " + m.err.Error()))
	}
	
	title := m.app.styles.Title.Render("Installed Plugins")
	
	if len(m.plugins) == 0 {
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", "No plugins loaded."))
	}

	var sb strings.Builder
	sb.WriteString(fmt.Sprintf("%-25s %-15s %-10s %-30s\n", "ID", "CATEGORY", "VERSION", "DESCRIPTION"))
	sb.WriteString(strings.Repeat("─", 85) + "\n")
	
	for _, p := range m.plugins {
		id := p["id"].(string)
		cat := p["category"].(string)
		ver := p["version"].(string)
		desc := p["description"].(string)
		
		if len(desc) > 28 {
			desc = desc[:25] + "..."
		}
		
		sb.WriteString(fmt.Sprintf("%-25s %-15s %-10s %-30s\n", id, cat, ver, desc))
	}

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", sb.String()))
}

func (m *PluginsModel) Resize(w, h int) {
	m.width = w
	m.height = h
}

type pluginsLoadedMsg struct {
	plugins []map[string]interface{}
}

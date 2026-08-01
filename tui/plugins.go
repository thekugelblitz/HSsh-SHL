package tui

import (
	"fmt"
	"strings"

	"charm.land/bubbles/v2/textinput"
	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

type pluginState int

const (
	stateList pluginState = iota
	stateForm
)

type PluginsModel struct {
	app    *AppModel
	width  int
	height int

	plugins []map[string]interface{}
	err     error

	state   pluginState
	cursor  int
	inputs  []textinput.Model
	params  []map[string]interface{}
	focus   int
}

func NewPlugins(app *AppModel) *PluginsModel {
	return &PluginsModel{
		app:   app,
		state: stateList,
	}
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
	var cmds []tea.Cmd

	switch msg := msg.(type) {
	case pluginsLoadedMsg:
		m.plugins = msg.plugins
		m.err = nil
		m.state = stateList
		m.cursor = 0

	case errMsg:
		m.err = msg.err

	case tea.KeyMsg:
		switch m.state {
		case stateList:
			switch msg.String() {
			case "r":
				return m, m.Load()
			case "up", "k":
				if m.cursor > 0 {
					m.cursor--
				}
			case "down", "j":
				if m.cursor < len(m.plugins)-1 {
					m.cursor++
				}
			case "enter":
				if len(m.plugins) > 0 {
					m.initForm()
				}
			}

		case stateForm:
			switch msg.String() {
			case "esc":
				m.state = stateList
			case "up", "shift+tab":
				m.focus = (m.focus - 1 + len(m.inputs)) % len(m.inputs)
				cmds = append(cmds, m.updateFocus())
			case "down", "tab":
				m.focus = (m.focus + 1) % len(m.inputs)
				cmds = append(cmds, m.updateFocus())
			case "enter":
				if m.focus == len(m.inputs)-1 {
					// Submit form
					return m, m.submitJob()
				}
				m.focus = (m.focus + 1) % len(m.inputs)
				cmds = append(cmds, m.updateFocus())
			default:
				for i := range m.inputs {
					var cmd tea.Cmd
					m.inputs[i], cmd = m.inputs[i].Update(msg)
					cmds = append(cmds, cmd)
				}
			}
		}
	}
	
	if m.state == stateForm {
		// Just handle cursor blinks and non-key messages
		if _, ok := msg.(tea.KeyMsg); !ok {
			for i := range m.inputs {
				var cmd tea.Cmd
				m.inputs[i], cmd = m.inputs[i].Update(msg)
				if cmd != nil {
					cmds = append(cmds, cmd)
				}
			}
		}
	}

	return m, tea.Batch(cmds...)
}

func (m *PluginsModel) initForm() {
	p := m.plugins[m.cursor]
	rawParams := p["params"]
	
	m.params = []map[string]interface{}{}
	m.inputs = []textinput.Model{}
	
	if rawParams != nil {
		for _, param := range rawParams.([]interface{}) {
			pm := param.(map[string]interface{})
			m.params = append(m.params, pm)
		}
	}

	if len(m.params) == 0 {
		m.params = append(m.params, map[string]interface{}{
			"name":        "_raw_args",
			"description": "Raw Arguments",
			"required":    false,
		})
	}
	
	for _, pm := range m.params {
		ti := textinput.New()
		
		placeholder := fmt.Sprintf("Enter %s...", pm["name"])
		if pm["name"] == "_raw_args" {
			placeholder = "e.g. -sql or user domain.com"
		}
		
		ti.Placeholder = placeholder
		ti.CharLimit = 156
		ti.SetWidth(40)
		m.inputs = append(m.inputs, ti)
	}
	
	// Add submit button mock input
	m.inputs = append(m.inputs, textinput.New())
	m.inputs[len(m.inputs)-1].SetValue("[ Submit Job ]")
	
	m.focus = 0
	m.state = stateForm
	m.updateFocus()
}

func (m *PluginsModel) updateFocus() tea.Cmd {
	var cmds []tea.Cmd
	for i := range m.inputs {
		if i == m.focus {
			cmds = append(cmds, m.inputs[i].Focus())
		} else {
			m.inputs[i].Blur()
		}
	}
	return tea.Batch(cmds...)
}

func (m *PluginsModel) submitJob() tea.Cmd {
	p := m.plugins[m.cursor]
	pluginID := p["id"].(string)
	
	params := make(map[string]string)
	for i, pm := range m.params {
		params[pm["name"].(string)] = m.inputs[i].Value()
	}
	
	return func() tea.Msg {
		resp, err := m.app.client.RunJob(pluginID, params)
		if err != nil {
			return errMsg{err}
		}
		if !resp.Success {
			return errMsg{fmt.Errorf(resp.Error)}
		}
		
		var jobID string
		if data, ok := resp.Data.(map[string]interface{}); ok {
			if id, ok := data["job_id"].(string); ok {
				jobID = id
			}
		}
		
		if jobID != "" {
			return viewJobLogsMsg{jobID}
		}
		return switchViewMsg{ViewJobs}
	}
}

func (m *PluginsModel) View() tea.View {
	if m.err != nil {
		return tea.NewView(m.app.styles.ErrorMsg.Render("Error: " + m.err.Error()))
	}
	
	if m.state == stateList {
		return m.viewList()
	}
	return m.viewForm()
}

func (m *PluginsModel) viewList() tea.View {
	title := m.app.styles.Title.Render("Installed Plugins")
	
	if len(m.plugins) == 0 {
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", "No plugins loaded."))
	}

	var sb strings.Builder
	sb.WriteString(fmt.Sprintf("  %-25s %-15s %-10s %-30s\n", "ID", "CATEGORY", "VERSION", "DESCRIPTION"))
	sb.WriteString(strings.Repeat("─", 85) + "\n")
	
	for i, p := range m.plugins {
		id := p["id"].(string)
		cat := p["category"].(string)
		ver := p["version"].(string)
		desc := p["description"].(string)
		
		if len(desc) > 28 {
			desc = desc[:25] + "..."
		}
		
		cursor := "  "
		style := lipgloss.NewStyle()
		if i == m.cursor {
			cursor = m.app.styles.ActiveTab.Render("▶ ")
			style = lipgloss.NewStyle().Foreground(m.app.styles.Theme.Primary).Bold(true)
		}
		
		line := fmt.Sprintf("%-25s %-15s %-10s %-30s", id, cat, ver, desc)
		sb.WriteString(cursor + style.Render(line) + "\n")
	}

	sb.WriteString("\n" + m.app.styles.Subtitle.Render("  ↑/↓: Navigate • Enter: Select • r: Reload"))

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", sb.String()))
}

func (m *PluginsModel) viewForm() tea.View {
	p := m.plugins[m.cursor]
	
	title := m.app.styles.Title.Render(fmt.Sprintf("Run Plugin: %s", p["id"]))
	desc := lipgloss.NewStyle().Italic(true).Render(p["description"].(string))
	
	var sb strings.Builder
	sb.WriteString(title + "\n" + desc + "\n\n")
	
	for i, pm := range m.params {
		req := ""
		if pm["required"].(bool) {
			req = lipgloss.NewStyle().Foreground(m.app.styles.Theme.Error).Render("*")
		}
		label := pm["name"].(string)
		if label == "_raw_args" {
			label = "Raw Arguments"
		}
		sb.WriteString(fmt.Sprintf(" %s%s:\n", label, req))
		sb.WriteString(m.inputs[i].View() + "\n\n")
	}
	
	submitStyle := m.app.styles.InactiveTab
	if m.focus == len(m.inputs)-1 {
		submitStyle = m.app.styles.ActiveTab
	}
	sb.WriteString(submitStyle.Render(m.inputs[len(m.inputs)-1].Value()) + "\n\n")
	
	sb.WriteString(m.app.styles.Subtitle.Render("  ↑/↓: Navigate • Enter: Submit • Esc: Cancel"))
	
	formView := sb.String()

	// Help Text View
	helpStr := ""
	if ht, ok := p["help_text"].(string); ok && ht != "" && ht != "No help found in script." {
		helpTitle := lipgloss.NewStyle().Foreground(m.app.styles.Theme.Primary).Bold(true).Render("Script Help/Usage:")
		helpText := m.app.styles.Subtitle.Render(ht)
		
		helpBox := lipgloss.NewStyle().
			Border(lipgloss.RoundedBorder()).
			BorderForeground(m.app.styles.Theme.Border).
			Padding(1, 2).
			Render(lipgloss.JoinVertical(lipgloss.Left, helpTitle, "", helpText))
		
		helpStr = "   " + helpBox
	}
	
	if helpStr != "" {
		return tea.NewView(lipgloss.JoinHorizontal(lipgloss.Top, formView, helpStr))
	}
	
	return tea.NewView(formView)
}

func (m *PluginsModel) Resize(w, h int) {
	m.width = w
	m.height = h
}

type pluginsLoadedMsg struct {
	plugins []map[string]interface{}
}

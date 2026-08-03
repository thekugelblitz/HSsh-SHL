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

// Category filter options
var categoryFilters = []string{
	"all", "maintenance", "security", "wordpress", "mysql",
	"performance", "dns", "filesystem", "backups", "utilities",
}

type PluginsModel struct {
	app    *AppModel
	width  int
	height int

	plugins  []map[string]interface{}
	filtered []map[string]interface{} // filtered view
	err      error

	state      pluginState
	cursor     int
	scroll     int
	inputs     []textinput.Model
	params     []map[string]interface{}
	focus      int
	catFilter  int    // index into categoryFilters
	searchText string // search filter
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
			return errMsg{fmt.Errorf("%s", resp.Error)}
		}

		plugins := []map[string]interface{}{}
		for _, p := range resp.Data.([]interface{}) {
			plugins = append(plugins, p.(map[string]interface{}))
		}

		return pluginsLoadedMsg{plugins}
	}
}

func (m *PluginsModel) Init() tea.Cmd { return nil }

func (m *PluginsModel) applyFilter() {
	cat := categoryFilters[m.catFilter]
	search := strings.ToLower(m.searchText)

	m.filtered = nil
	for _, p := range m.plugins {
		// Category filter
		if cat != "all" {
			pCat := fmt.Sprintf("%v", p["category"])
			if pCat != cat {
				continue
			}
		}

		// Search filter
		if search != "" {
			name := strings.ToLower(fmt.Sprintf("%v", p["id"]))
			desc := strings.ToLower(fmt.Sprintf("%v", p["description"]))
			catStr := strings.ToLower(fmt.Sprintf("%v", p["category"]))
			if !strings.Contains(name, search) &&
				!strings.Contains(desc, search) &&
				!strings.Contains(catStr, search) {
				continue
			}
		}

		m.filtered = append(m.filtered, p)
	}

	if m.cursor >= len(m.filtered) {
		m.cursor = len(m.filtered) - 1
		if m.cursor < 0 {
			m.cursor = 0
		}
	}
	m.scroll = 0
}

func (m *PluginsModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	var cmds []tea.Cmd

	switch msg := msg.(type) {
	case pluginsLoadedMsg:
		m.plugins = msg.plugins
		m.err = nil
		m.state = stateList
		m.applyFilter()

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
					if m.cursor < m.scroll {
						m.scroll = m.cursor
					}
				}
			case "down", "j":
				if m.cursor < len(m.filtered)-1 {
					m.cursor++
					visibleRows := m.height - 14
					if visibleRows < 3 {
						visibleRows = 3
					}
					if m.cursor >= m.scroll+visibleRows {
						m.scroll = m.cursor - visibleRows + 1
					}
				}
			case "enter":
				if len(m.filtered) > 0 {
					m.initForm()
				}
			case "tab":
				// Cycle category filter forward
				m.catFilter = (m.catFilter + 1) % len(categoryFilters)
				m.applyFilter()
			case "shift+tab":
				// Cycle category filter backward
				m.catFilter = (m.catFilter - 1 + len(categoryFilters)) % len(categoryFilters)
				m.applyFilter()
			case "/":
				// Toggle search (simplified: just cycle through)
				if m.searchText != "" {
					m.searchText = ""
				}
				m.applyFilter()
			}

		case stateForm:
			switch msg.String() {
			case "esc":
				m.state = stateList
			case "ctrl+up", "shift+tab":
				m.focus = (m.focus - 1 + len(m.inputs)) % len(m.inputs)
				cmds = append(cmds, m.updateFocus())
			case "ctrl+down":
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
		// Handle cursor blinks and non-key messages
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
	p := m.filtered[m.cursor]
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
		ti.CharLimit = 256
		ti.SetWidth(40)
		m.inputs = append(m.inputs, ti)
	}

	// Add submit button mock input
	m.inputs = append(m.inputs, textinput.New())
	m.inputs[len(m.inputs)-1].SetValue("[ ▶ Run Job ]")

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
	p := m.filtered[m.cursor]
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
			return errMsg{fmt.Errorf("%s", resp.Error)}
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
	title := m.app.styles.Title.Render("🔌 Plugins")

	// Category tabs
	var tabs strings.Builder
	tabs.WriteString("  ")
	for i, cat := range categoryFilters {
		label := strings.Title(cat)
		if cat == "all" {
			label = "All"
		}
		if i == m.catFilter {
			style := lipgloss.NewStyle().
				Foreground(m.app.styles.Theme.Background).
				Background(m.app.styles.CategoryColor(cat)).
				Bold(true).
				PaddingLeft(1).
				PaddingRight(1)
			tabs.WriteString(style.Render(label) + " ")
		} else {
			tabs.WriteString(m.app.styles.Subtitle.Render(label) + " ")
		}
	}

	if len(m.filtered) == 0 {
		emptyMsg := m.app.styles.Subtitle.Render("\n  No plugins match the current filter.")
		return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", tabs.String(), emptyMsg))
	}

	var sb strings.Builder

	// Column headers
	headerFmt := fmt.Sprintf("  %-3s %-25s %-14s %-8s %-5s %-6s %s",
		"", "ID", "CATEGORY", "VERSION", "RUNS", "OK %", "DESCRIPTION")
	sb.WriteString(m.app.styles.TableHeader.Render(headerFmt) + "\n")
	sb.WriteString("  " + m.app.styles.Subtitle.Render(strings.Repeat("─", 90)) + "\n")

	// Visible rows
	visibleRows := m.height - 14
	if visibleRows < 3 {
		visibleRows = 3
	}
	endIdx := m.scroll + visibleRows
	if endIdx > len(m.filtered) {
		endIdx = len(m.filtered)
	}

	for i := m.scroll; i < endIdx; i++ {
		p := m.filtered[i]
		id := fmt.Sprintf("%v", p["id"])
		cat := fmt.Sprintf("%v", p["category"])
		ver := fmt.Sprintf("%v", p["version"])
		desc := fmt.Sprintf("%v", p["description"])

		if len(id) > 23 {
			id = id[:20] + "..."
		}
		if len(desc) > 30 {
			desc = desc[:27] + "..."
		}

		// Stats
		totalRuns := 0
		if tr, ok := p["total_runs"]; ok {
			switch v := tr.(type) {
			case float64:
				totalRuns = int(v)
			}
		}
		successRate := 0.0
		if sr, ok := p["success_rate"]; ok {
			switch v := sr.(type) {
			case float64:
				successRate = v
			}
		}

		runsStr := fmt.Sprintf("%d", totalRuns)
		rateStr := ""
		if totalRuns > 0 {
			rateStr = fmt.Sprintf("%.0f%%", successRate)
		}

		// Category colored
		catColor := m.app.styles.CategoryColor(cat)
		catStyled := lipgloss.NewStyle().Foreground(catColor).Render(cat)

		// Build row
		cursor := "  "
		if i == m.cursor {
			cursor = m.app.styles.ActiveTab.Render("▶ ")
		}

		rowStyle := lipgloss.NewStyle()
		if i == m.cursor {
			rowStyle = lipgloss.NewStyle().Foreground(m.app.styles.Theme.Primary).Bold(true)
		}

		line := fmt.Sprintf("%-25s %-14s %-8s %-5s %-6s %s",
			rowStyle.Render(id), catStyled, rowStyle.Render(ver),
			rowStyle.Render(runsStr), rowStyle.Render(rateStr),
			rowStyle.Render(desc))

		sb.WriteString(cursor + line + "\n")
	}

	// Scroll indicator
	if len(m.filtered) > visibleRows {
		scrollInfo := fmt.Sprintf("  %d-%d of %d plugins",
			m.scroll+1, endIdx, len(m.filtered))
		sb.WriteString(m.app.styles.Subtitle.Render(scrollInfo) + "\n")
	}

	helpText := "  ↑/↓: Navigate • Enter: Run • Tab: Category • r: Reload"
	sb.WriteString("\n" + m.app.styles.Subtitle.Render(helpText))

	return tea.NewView(lipgloss.JoinVertical(lipgloss.Left, title, "", tabs.String(), "", sb.String()))
}

func (m *PluginsModel) viewForm() tea.View {
	p := m.filtered[m.cursor]

	title := m.app.styles.Title.Render(fmt.Sprintf("▶ Run: %s", p["id"]))
	desc := lipgloss.NewStyle().Italic(true).Foreground(m.app.styles.Theme.Muted).Render(fmt.Sprintf("%v", p["description"]))

	var sb strings.Builder
	sb.WriteString(title + "\n" + desc + "\n\n")

	for i, pm := range m.params {
		req := ""
		if r, ok := pm["required"].(bool); ok && r {
			req = lipgloss.NewStyle().Foreground(m.app.styles.Theme.Error).Render("*")
		}
		label := fmt.Sprintf("%v", pm["name"])
		if label == "_raw_args" {
			label = "Arguments"
		}
		sb.WriteString(fmt.Sprintf(" %s%s:\n", label, req))
		sb.WriteString(m.inputs[i].View() + "\n\n")
	}

	submitStyle := m.app.styles.InactiveTab
	if m.focus == len(m.inputs)-1 {
		submitStyle = lipgloss.NewStyle().
			Foreground(m.app.styles.Theme.Background).
			Background(m.app.styles.Theme.Success).
			Bold(true).
			PaddingLeft(2).
			PaddingRight(2)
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

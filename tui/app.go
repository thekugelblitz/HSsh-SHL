package tui

import (
	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"

	"github.com/hostingspell/hssh/internal/ipc"
)

// AppModel is the top-level Bubble Tea model.
type AppModel struct {
	client *ipc.Client
	styles *Styles
	keys   KeyMap

	width  int
	height int

	activeView View
	sidebar    *SidebarModel
	dashboard  *DashboardModel
	jobs       *JobsModel
	plugins    *PluginsModel
	logs       *LogsModel
}

// View represents an active screen in the main panel.
type View int

const (
	ViewDashboard View = iota
	ViewJobs
	ViewPlugins
	ViewLogs
)

// NewApp creates the main TUI application model.
func NewApp(client *ipc.Client) *AppModel {
	styles := NewStyles(DefaultTheme())
	keys := DefaultKeyMap()

	app := &AppModel{
		client:     client,
		styles:     styles,
		keys:       keys,
		activeView: ViewDashboard,
	}

	app.sidebar = NewSidebar(app)
	app.dashboard = NewDashboard(app)
	app.jobs = NewJobs(app)
	app.plugins = NewPlugins(app)
	app.logs = NewLogs(app)

	return app
}

// Init initializes the application and starts any initial commands.
func (m *AppModel) Init() tea.Cmd {
	return tea.Batch(
		m.dashboard.Init(),
		m.sidebar.Init(),
	)
}

// Update handles incoming messages and updates the application state.
func (m *AppModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	var cmds []tea.Cmd

	switch msg := msg.(type) {
	case tea.KeyMsg:
		switch {
		case msg.String() == "ctrl+c" || msg.String() == "q":
			return m, tea.Quit
		}

	case tea.WindowSizeMsg:
		m.width = msg.Width
		m.height = msg.Height
		
		// Adjust sizes for layout
		sidebarWidth := 24
		mainWidth := m.width - sidebarWidth - 4 // minus margins/borders
		mainHeight := m.height - 2

		m.styles.Sidebar = m.styles.Sidebar.Height(mainHeight)
		m.styles.MainPanel = m.styles.MainPanel.Width(mainWidth).Height(mainHeight)

		// Propagate resize
		m.sidebar.Resize(sidebarWidth, mainHeight)
		m.dashboard.Resize(mainWidth, mainHeight)
		m.jobs.Resize(mainWidth, mainHeight)
		m.plugins.Resize(mainWidth, mainHeight)
		m.logs.Resize(mainWidth, mainHeight)

	case switchViewMsg:
		m.activeView = msg.view
		// Trigger load for the new view
		switch m.activeView {
		case ViewDashboard:
			cmds = append(cmds, m.dashboard.Load())
		case ViewJobs:
			cmds = append(cmds, m.jobs.Load())
		case ViewPlugins:
			cmds = append(cmds, m.plugins.Load())
		case ViewLogs:
			cmds = append(cmds, m.logs.Load())
		}
	
	case viewJobLogsMsg:
		m.activeView = ViewLogs
		cmds = append(cmds, m.logs.SetJob(msg.jobID))
		// Optional: also update sidebar visually to point to Logs if desired.
		// For now, setting activeView is enough to switch the main pane.
		// Let's actually update sidebar selection for consistency:
		m.sidebar.selected = 3
	}

	// Update sidebar
	sm, cmd := m.sidebar.Update(msg)
	m.sidebar = sm.(*SidebarModel)
	cmds = append(cmds, cmd)

	// Update active view
	switch m.activeView {
	case ViewDashboard:
		dm, cmd := m.dashboard.Update(msg)
		m.dashboard = dm.(*DashboardModel)
		cmds = append(cmds, cmd)
	case ViewJobs:
		jm, cmd := m.jobs.Update(msg)
		m.jobs = jm.(*JobsModel)
		cmds = append(cmds, cmd)
	case ViewPlugins:
		pm, cmd := m.plugins.Update(msg)
		m.plugins = pm.(*PluginsModel)
		cmds = append(cmds, cmd)
	case ViewLogs:
		lm, cmd := m.logs.Update(msg)
		m.logs = lm.(*LogsModel)
		cmds = append(cmds, cmd)
	}

	return m, tea.Batch(cmds...)
}

// View renders the application.
func (m *AppModel) View() tea.View {
	if m.width == 0 {
		return tea.NewView("Initializing...")
	}

	var mainContent string
	switch m.activeView {
	case ViewDashboard:
		mainContent = m.dashboard.View().Content
	case ViewJobs:
		mainContent = m.jobs.View().Content
	case ViewPlugins:
		mainContent = m.plugins.View().Content
	case ViewLogs:
		mainContent = m.logs.View().Content
	}

	content := m.styles.App.Render(
		lipgloss.JoinHorizontal(lipgloss.Top,
			m.styles.Sidebar.Render(m.sidebar.View().Content),
			m.styles.MainPanel.Render(mainContent),
		),
	)
	
	v := tea.NewView(content)
	v.AltScreen = true
	return v
}

// Messages

type switchViewMsg struct {
	view View
}

type viewJobLogsMsg struct {
	jobID string
}

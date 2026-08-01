// Package plugin defines the plugin metadata model, parameter declarations,
// and category taxonomy for the hssh plugin system.
package plugin

import "time"

// Category is the functional group a plugin belongs to.
type Category string

const (
	CategoryMaintenance  Category = "maintenance"
	CategorySecurity     Category = "security"
	CategoryWordPress    Category = "wordpress"
	CategoryMySQL        Category = "mysql"
	CategoryPerformance  Category = "performance"
	CategoryDNS          Category = "dns"
	CategoryFilesystem   Category = "filesystem"
	CategoryBackups      Category = "backups"
	CategoryUtilities    Category = "utilities"
	CategoryNetwork      Category = "network"
	CategoryMail         Category = "mail"
	CategoryAbuse        Category = "abuse"
	CategoryCloudLinux   Category = "cloudlinux"
	CategoryCustom       Category = "custom"
)

// ParamType defines the data type for a plugin parameter.
type ParamType string

const (
	ParamString  ParamType = "string"
	ParamBool    ParamType = "bool"
	ParamInt     ParamType = "int"
	ParamPath    ParamType = "path"
	ParamSelect  ParamType = "select"
)

// Param declares a single parameter a plugin accepts.
type Param struct {
	Name        string    `yaml:"name"        json:"name"`
	Type        ParamType `yaml:"type"        json:"type"`
	Description string    `yaml:"description" json:"description"`
	Required    bool      `yaml:"required"    json:"required"`
	Default     string    `yaml:"default"     json:"default,omitempty"`
	Options     []string  `yaml:"options"     json:"options,omitempty"` // For ParamSelect
}

// Requirements declares system prerequisites for a plugin.
type Requirements struct {
	Root           bool     `yaml:"root"            json:"root"`
	CPanel         bool     `yaml:"cpanel"          json:"cpanel"`
	CloudLinux     bool     `yaml:"cloudlinux"      json:"cloudlinux"`
	LiteSpeed      bool     `yaml:"litespeed"       json:"litespeed"`
	Commands       []string `yaml:"commands"        json:"commands,omitempty"`        // Required binaries
	MinBashVersion string   `yaml:"min_bash_version" json:"min_bash_version,omitempty"`
}

// Plugin holds the complete metadata for a single hssh plugin.
type Plugin struct {
	// Identity
	ID          string   `yaml:"id"          json:"id"`
	Name        string   `yaml:"name"        json:"name"`
	Version     string   `yaml:"version"     json:"version"`
	Author      string   `yaml:"author"      json:"author"`
	Description string   `yaml:"description" json:"description"`
	HelpText    string   `yaml:"-"           json:"help_text"` // Extracted from script
	Tags        []string `yaml:"tags"        json:"tags,omitempty"`

	// Classification
	Category Category `yaml:"category" json:"category"`

	// Execution
	ScriptPath   string        `yaml:"script"       json:"script"`
	Timeout      int           `yaml:"timeout"      json:"timeout"`       // Seconds, 0 = use default
	Parallel     bool          `yaml:"parallel"     json:"parallel"`      // Can run multiple instances
	Idempotent   bool          `yaml:"idempotent"   json:"idempotent"`    // Safe to re-run
	Destructive  bool          `yaml:"destructive"  json:"destructive"`   // Requires confirmation

	// Parameters
	Params []Param `yaml:"params" json:"params,omitempty"`

	// Requirements
	Requirements Requirements `yaml:"requirements" json:"requirements"`

	// Runtime stats (populated by registry, not stored in YAML)
	LastRun        *time.Time `yaml:"-" json:"last_run,omitempty"`
	TotalRuns      int        `yaml:"-" json:"total_runs"`
	SuccessCount   int        `yaml:"-" json:"success_count"`
	FailureCount   int        `yaml:"-" json:"failure_count"`
	AvgDurationSec float64   `yaml:"-" json:"avg_duration_sec"`

	// Resolved paths (set by loader, not stored in YAML)
	BasePath string `yaml:"-" json:"-"` // Directory containing plugin.yaml
}

// SuccessRate returns the success percentage (0-100).
func (p *Plugin) SuccessRate() float64 {
	if p.TotalRuns == 0 {
		return 0
	}
	return float64(p.SuccessCount) / float64(p.TotalRuns) * 100
}

// ResolvedScriptPath returns the absolute path to the plugin's bash script.
func (p *Plugin) ResolvedScriptPath() string {
	if p.BasePath == "" {
		return p.ScriptPath
	}
	return p.BasePath + "/" + p.ScriptPath
}

// HasParam checks if the plugin declares a parameter with the given name.
func (p *Plugin) HasParam(name string) bool {
	for _, param := range p.Params {
		if param.Name == name {
			return true
		}
	}
	return false
}

// RequiredParams returns only the parameters marked as required.
func (p *Plugin) RequiredParams() []Param {
	var required []Param
	for _, param := range p.Params {
		if param.Required {
			required = append(required, param)
		}
	}
	return required
}

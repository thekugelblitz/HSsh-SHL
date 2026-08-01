// Package plugin — loader.go scans directories for plugin.yaml files
// and loads them into Plugin metadata structs.
package plugin

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"

	hsshlog "github.com/hostingspell/hssh/internal/log"
	"gopkg.in/yaml.v3"
)

// Loader scans directories and loads plugin metadata.
type Loader struct {
	logger *hsshlog.Logger
}

// NewLoader creates a new plugin loader.
func NewLoader(logger *hsshlog.Logger) *Loader {
	return &Loader{logger: logger}
}

// LoadDirectory scans a directory for plugin.yaml files and returns all
// successfully loaded plugins. Each plugin must be in its own subdirectory
// with a plugin.yaml file.
//
// Expected structure:
//
//	plugins/
//	  maintenance/
//	    trashclean/
//	      plugin.yaml
//	      trashclean.sh
func (l *Loader) LoadDirectory(dir string) ([]*Plugin, error) {
	if _, err := os.Stat(dir); os.IsNotExist(err) {
		return nil, nil // Directory doesn't exist, not an error
	}

	var plugins []*Plugin

	err := filepath.WalkDir(dir, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return nil // Skip errors, continue walking
		}

		if d.IsDir() || d.Name() != "plugin.yaml" {
			return nil
		}

		p, err := l.loadPluginFile(path)
		if err != nil {
			l.logger.Warn("Failed to load plugin",
				"path", path,
				"error", err,
			)
			return nil // Skip bad plugins, continue
		}

		plugins = append(plugins, p)
		return nil
	})

	if err != nil {
		return nil, fmt.Errorf("scanning directory %s: %w", dir, err)
	}

	return plugins, nil
}

// loadPluginFile reads and parses a single plugin.yaml file.
func (l *Loader) loadPluginFile(path string) (*Plugin, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("reading %s: %w", path, err)
	}

	var p Plugin
	if err := yaml.Unmarshal(data, &p); err != nil {
		return nil, fmt.Errorf("parsing %s: %w", path, err)
	}

	// Set the base path to the directory containing plugin.yaml
	p.BasePath = filepath.Dir(path)

	// Validate required fields
	if p.ID == "" {
		return nil, fmt.Errorf("plugin at %s has no id", path)
	}
	if p.Name == "" {
		p.Name = p.ID
	}
	if p.Version == "" {
		p.Version = "0.0.0"
	}
	if p.Category == "" {
		// Try to infer category from parent directory name
		parentDir := filepath.Base(filepath.Dir(p.BasePath))
		p.Category = Category(parentDir)
	}

	// Verify script file exists
	if p.ScriptPath != "" {
		scriptAbsPath := p.ResolvedScriptPath()
		if _, err := os.Stat(scriptAbsPath); os.IsNotExist(err) {
			l.logger.Warn("Plugin script not found",
				"plugin", p.ID,
				"script", scriptAbsPath,
			)
		} else {
			p.HelpText = extractHelpText(scriptAbsPath)
		}
	}

	l.logger.Debug("Plugin loaded",
		"id", p.ID,
		"name", p.Name,
		"version", p.Version,
		"category", p.Category,
	)

	return &p, nil
}

func extractHelpText(scriptPath string) string {
	data, err := os.ReadFile(scriptPath)
	if err != nil {
		return ""
	}
	lines := strings.Split(string(data), "\n")
	var helpLines []string
	
	inHelpBlock := false
	blockType := ""
	for _, line := range lines {
		trimmed := strings.TrimSpace(line)
		
		if !inHelpBlock {
			if strings.Contains(strings.ToLower(trimmed), "usage:") {
				inHelpBlock = true
				if strings.HasPrefix(trimmed, "#") {
					blockType = "#"
				} else if strings.HasPrefix(trimmed, "echo") {
					blockType = "echo"
				} else {
					blockType = "other"
				}
				helpLines = append(helpLines, trimmed)
			}
		} else {
			if trimmed == "" {
				break
			}
			if blockType == "#" && !strings.HasPrefix(trimmed, "#") {
				break
			}
			if blockType == "echo" && !strings.HasPrefix(trimmed, "echo") {
				break
			}
			helpLines = append(helpLines, trimmed)
			if len(helpLines) > 10 {
				break
			}
		}
	}
	
	if len(helpLines) == 0 {
		return "No help found in script."
	}
	
	for i, l := range helpLines {
		helpLines[i] = strings.ReplaceAll(l, "echo -e \"", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "echo \"", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "\"", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "\\n", "\n")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "${RESET}", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "${RED}", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "${YELLOW}", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "${BOLD}", "")
		helpLines[i] = strings.ReplaceAll(helpLines[i], "${NC}", "")
	}
	
	return strings.Join(helpLines, "\n")
}

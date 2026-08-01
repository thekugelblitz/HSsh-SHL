package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func main() {
	sourceDir := "shlibrary"
	destDir := "plugins"

	files, err := os.ReadDir(sourceDir)
	if err != nil {
		panic(err)
	}

	for _, file := range files {
		if file.IsDir() {
			continue
		}

		name := file.Name()
		if name == ".DS_Store" {
			continue
		}

		id := strings.TrimSuffix(name, filepath.Ext(name))
		category := inferCategory(id)

		pluginDir := filepath.Join(destDir, category, id)
		os.MkdirAll(pluginDir, 0755)

		// Create plugin.yaml
		yamlContent := fmt.Sprintf(`id: %s
name: %s
version: 1.0.0
author: HostingSpell
description: Migrated from shlibrary/%s
category: %s
script: %s
timeout: 3600
parallel: false
idempotent: false
destructive: false
requirements:
  root: true
`, id, id, name, category, name)

		os.WriteFile(filepath.Join(pluginDir, "plugin.yaml"), []byte(yamlContent), 0644)

		// Read and harden shell script
		scriptBytes, err := os.ReadFile(filepath.Join(sourceDir, name))
		if err != nil {
			panic(err)
		}

		scriptContent := string(scriptBytes)
		if !strings.HasPrefix(scriptContent, "#!") {
			scriptContent = "#!/bin/bash\n" + scriptContent
		}

		// Insert set -euo pipefail right after shebang if not present
		lines := strings.Split(scriptContent, "\n")
		var newLines []string
		hasStrict := false
		for i, line := range lines {
			if strings.Contains(line, "set -e") || strings.Contains(line, "set -u") {
				hasStrict = true
			}
			newLines = append(newLines, line)
			if i == 0 && strings.HasPrefix(line, "#!") {
				if !hasStrict {
					newLines = append(newLines, "set -euo pipefail")
					hasStrict = true
				}
			}
		}

		hardenedScript := strings.Join(newLines, "\n")
		destScriptPath := filepath.Join(pluginDir, name)
		os.WriteFile(destScriptPath, []byte(hardenedScript), 0755)

		fmt.Printf("Converted %s -> %s\n", name, pluginDir)
	}
}

func inferCategory(id string) string {
	lowerID := strings.ToLower(id)
	if strings.Contains(lowerID, "mysql") || strings.Contains(lowerID, "query") || strings.Contains(lowerID, "db") {
		return "mysql"
	}
	if strings.Contains(lowerID, "wp") || strings.Contains(lowerID, "wordpress") {
		return "wordpress"
	}
	if strings.Contains(lowerID, "sec") || strings.Contains(lowerID, "abuse") || strings.Contains(lowerID, "csf") || strings.Contains(lowerID, "compromise") || strings.Contains(lowerID, "logs") {
		return "security"
	}
	if strings.Contains(lowerID, "dns") || strings.Contains(lowerID, "ip") {
		return "dns"
	}
	if strings.Contains(lowerID, "backup") {
		return "backups"
	}
	if strings.Contains(lowerID, "load") || strings.Contains(lowerID, "cache") || strings.Contains(lowerID, "stats") || lowerID == "lcs" {
		return "performance"
	}
	if strings.Contains(lowerID, "clean") || strings.Contains(lowerID, "temp") || strings.Contains(lowerID, "fixperms") || lowerID == "rchk" {
		return "maintenance"
	}
	if strings.Contains(lowerID, "hd") || strings.Contains(lowerID, "fdl") || strings.Contains(lowerID, "file") {
		return "filesystem"
	}
	return "utilities"
}

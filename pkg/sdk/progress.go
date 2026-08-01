package sdk

import "fmt"

// Progress tracks execution progress.
type Progress struct {
	Percent     float64
	CurrentStep string
	TotalSteps  int
	StepIndex   int
	Message     string
	ETA         string
}

// String returns a formatted progress string.
func (p *Progress) String() string {
	if p.TotalSteps > 0 {
		return fmt.Sprintf("[%d/%d] (%.1f%%) %s", p.StepIndex, p.TotalSteps, p.Percent, p.Message)
	}
	return fmt.Sprintf("(%.1f%%) %s", p.Percent, p.Message)
}

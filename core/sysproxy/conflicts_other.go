//go:build !windows

package sysproxy

import "frieren.vpn/core/types"

func SetOwnSingBoxPID(_ int) {}

func DetectConflicts(frierenActive bool) types.ConflictReport {
	return types.ConflictReport{}
}

func ResolveConflicts() error {
	return nil
}

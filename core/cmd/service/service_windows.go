//go:build windows

package main

import (
	"context"

	"golang.org/x/sys/windows/svc"
)

const serviceName = "FrierenVpnService"

type frierenSvc struct {
	pipePath string
	geoDir   string
}

func (s *frierenSvc) Execute(args []string, r <-chan svc.ChangeRequest, changes chan<- svc.Status) (bool, uint32) {
	const accepted = svc.AcceptStop | svc.AcceptShutdown
	changes <- svc.Status{State: svc.StartPending}

	ctx, cancel := context.WithCancel(context.Background())
	errCh := make(chan error, 1)
	go func() {
		errCh <- runCoreDaemon(ctx, s.pipePath, s.geoDir, 0)
	}()

	changes <- svc.Status{State: svc.Running, Accepts: accepted}

	for {
		select {
		case c := <-r:
			switch c.Cmd {
			case svc.Interrogate:
				changes <- c.CurrentStatus
			case svc.Stop, svc.Shutdown:
				changes <- svc.Status{State: svc.StopPending}
				cancel()
				<-errCh
				return false, 0
			}
		case <-errCh:
			cancel()
			return false, 1
		}
	}
}

func isWindowsService() bool {
	ok, err := svc.IsWindowsService()
	return err == nil && ok
}

func runWindowsService(pipePath, geoDir string) error {
	return svc.Run(serviceName, &frierenSvc{
		pipePath: pipePath,
		geoDir:   geoDir,
	})
}

// Command catalogcheck uses the panel's generated protocol implementation.
// No hook is run. Machine-readable output is reserved for the build matrix.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/rowanchen-com/armilore-appstore/internal/catalog"
)

type build struct {
	Version string `json:"version"`
	Tag     string `json:"tag"`
}

func main() {
	panel := flag.String("panel", "", "require compatibility with this panel version")
	app := flag.String("matrix", "", "print the release matrix for a product")
	selection := flag.String("select", "all", "all, default, or one declared version")
	flag.Parse()
	if flag.NArg() != 1 {
		fail("usage: catalogcheck [options] apps")
	}
	products, err := catalog.Validate(flag.Arg(0), *panel)
	if err != nil {
		fail(err)
	}
	targets := 0
	for _, p := range products {
		targets += len(p.Targets())
		if p.ID != *app {
			continue
		}
		var builds []build
		for _, r := range p.Releases {
			if *selection != "all" && *selection != r.Version && !(*selection == "default" && p.DefaultVersion == r.Version) {
				continue
			}
			if r.ReleaseTag == "" || !strings.HasPrefix(r.ReleaseTag, "pkg-"+p.ID) {
				fail("invalid release tag for " + p.ID)
			}
			builds = append(builds, build{r.Version, r.ReleaseTag})
		}
		if len(builds) == 0 {
			fail("no matching release for " + p.ID)
		}
		if err := json.NewEncoder(os.Stdout).Encode(builds); err != nil {
			fail(err)
		}
		return
	}
	if *app != "" {
		fail("unknown application " + *app)
	}
	fmt.Printf("Catalog schema v%d: %d applications, %d deployment targets\n", catalog.SchemaVersion, len(products), targets)
}
func fail(err any) { fmt.Fprintln(os.Stderr, "catalog:", err); os.Exit(1) }

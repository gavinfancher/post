.PHONY: run demo test app install build cli clean

run:          ## run post from source (your accounts)
	swift run Post

demo:         ## run post with two made-up accounts, offline
	swift run Post --demo

test:         ## PostKit tests: parsing, building, the privacy filters
	swift test

app:          ## build build/post.app (needed for notifications and as a mailto: handler)
	./scripts/build-app.sh

install: app  ## copy post.app into /Applications
	rm -rf /Applications/post.app
	cp -R build/post.app /Applications/post.app

build: app   ## quit post, install the new build into /Applications and open it
	-osascript -e 'quit app "post"'
	@# quit returns before post has exited; opening it then fails with -600. Wait (up to 10 s).
	@for i in $$(seq 50); do pgrep -f /Applications/post.app/Contents/MacOS/Post >/dev/null || break; sleep 0.2; done
	rm -rf /Applications/post.app
	cp -R build/post.app /Applications/post.app
	open /Applications/post.app

cli: app      ## put the post command on your PATH (~/.local/bin/post → the app)
	mkdir -p $(HOME)/.local/bin
	ln -sf "$(CURDIR)/build/post.app/Contents/MacOS/Post" $(HOME)/.local/bin/post
	@echo "linked ~/.local/bin/post. Try: post config show"

clean:
	rm -rf .build build

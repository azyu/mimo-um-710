mimo: mimo.m dashboard.m dashboard.h $(wildcard location.local.h)
	$(CC) -Wall -Wextra -O2 -fobjc-arc -framework AppKit -I/opt/homebrew/include -L/opt/homebrew/lib -lusb-1.0 $(filter %.m,$^) -o $@

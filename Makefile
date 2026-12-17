mimo: mimo.m dashboard.m config.m dashboard.h
	$(CC) -Wall -Wextra -O2 -fobjc-arc -framework AppKit -I/opt/homebrew/include -L/opt/homebrew/lib -lusb-1.0 $(filter %.m,$^) -o $@

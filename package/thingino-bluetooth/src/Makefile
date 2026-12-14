#
# Thingino Bluetooth - Improv Wi-Fi GATT server
#

CROSS_COMPILE ?= mips-linux-gnu-
CC := $(CROSS_COMPILE)gcc
STRIP := $(CROSS_COMPILE)strip

TARGET := ble-provision
SOURCES := ble-provision.c improv/improv.c
OBJ := $(SOURCES:.c=.o)

NIMBLE_INCLUDE ?= /usr/include
NIMBLE_LIBDIR ?= /usr/lib

INCLUDES := -I. -I$(NIMBLE_INCLUDE)

CFLAGS := -Os -std=gnu99 -Wall -Wextra -fPIC \
	-DCONFIG_LINUX_BLE_STACK_APP=1 $(INCLUDES)
LDFLAGS := -L$(NIMBLE_LIBDIR)
LIBS := -lnimble -lpthread -lrt

.PHONY: all clean install

all: $(TARGET)

$(TARGET): $(OBJ)
	$(CC) $(LDFLAGS) -o $@ $^ $(LIBS)
	$(STRIP) --strip-unneeded $@

%.o: %.c
	$(CC) $(CFLAGS) -c -o $@ $<

clean:
	rm -f $(OBJ) $(TARGET)

install: $(TARGET)
	install -D -m 0755 $(TARGET) $(DESTDIR)/usr/bin/$(TARGET)

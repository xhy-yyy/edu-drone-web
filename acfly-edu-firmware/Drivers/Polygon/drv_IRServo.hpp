#pragma once

void IRServo_ControlServo(unsigned char angle);
void IRServo_IRData(unsigned char *data, unsigned char length);
void IRServo_CheckID(void);

void init_drv_IRServo();
#ifndef MY_CRC16_H
#define MY_CRC16_H

#include <stdint.h>
#include <stdio.h>

uint16_t my_crc16(uint8_t *buf,int len ,int invert);

#endif
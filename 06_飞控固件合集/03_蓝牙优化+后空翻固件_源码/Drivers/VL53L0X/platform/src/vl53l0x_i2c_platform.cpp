/*
 * COPYRIGHT (C) STMicroelectronics 2015. All rights reserved.
 *
 * This software is the confidential and proprietary information of
 * STMicroelectronics ("Confidential Information").  You shall not
 * disclose such Confidential Information and shall use it only in
 * accordance with the terms of the license agreement you entered into
 * with STMicroelectronics
 *
 * Programming Golden Rule: Keep it Simple!
 *
 */

/*!
 * \file   VL53L0X_platform.c
 * \brief  Code function defintions for Ewok Platform Layer
 *
 */

#include <stdio.h>    // sprintf(), vsnprintf(), printf()

#ifdef _MSC_VER
#define snprintf _snprintf
#endif

#include "vl53l0x_i2c_platform.h"
#include "vl53l0x_def.h"
#include "vl53l0x_platform_log.h"

#include "Basic.hpp"
#include "drv_ExtIIC.hpp"

#define VL53L0X_ADDR 				0x29

static uint8_t _I2CBuffer[8];

Static_AXIDMABuf uint8_t Tx_Buf[140];
__attribute__ ((aligned (4))) Static_AXIDMABuf uint8_t Rx_buf[140];	

#ifdef VL53L0X_LOG_ENABLE
#define trace_print(level, ...) trace_print_module_function(TRACE_MODULE_PLATFORM, level, TRACE_FUNCTION_NONE, ##__VA_ARGS__)
#define trace_i2c(...) trace_print_module_function(TRACE_MODULE_NONE, TRACE_LEVEL_NONE, TRACE_FUNCTION_I2C, ##__VA_ARGS__)
#endif



char  debug_string[VL53L0X_MAX_STRING_LENGTH_PLT];


#define MIN_COMMS_VERSION_MAJOR     1
#define MIN_COMMS_VERSION_MINOR     8
#define MIN_COMMS_VERSION_BUILD     1
#define MIN_COMMS_VERSION_REVISION  0

#define STATUS_OK              0x00
#define STATUS_FAIL            0x01

int32_t VL53L0X_comms_initialise(uint8_t comms_type, uint16_t comms_speed_khz)
{
    
    return STATUS_OK;
}

int32_t VL53L0X_comms_close(void)
{
    return STATUS_OK;
}

int32_t VL53L0X_write_multi(uint8_t address, uint8_t index, uint8_t *pdata, int32_t count)
{
    Tx_Buf[0] = index;
	
    memcpy(&Tx_Buf[1], pdata, count);
    ExtIIC_SendAddr7(VL53L0X_ADDR, Tx_Buf, count+1 );
    return STATUS_OK;
}

int32_t VL53L0X_read_multi(uint8_t address, uint8_t index, uint8_t *pdata, int32_t count)
{
    Tx_Buf[0] = index;

    ExtIIC_SendReceiveAddr7(VL53L0X_ADDR, Tx_Buf, 1, Rx_buf, count);
    memcpy(pdata,Rx_buf,count);
    return STATUS_OK;
}


int32_t VL53L0X_write_byte(uint8_t address, uint8_t index, uint8_t data)
{
    int32_t status = STATUS_OK;
	Tx_Buf[0] = index;
  
    Tx_Buf[1] = data;
    ExtIIC_SendAddr7(VL53L0X_ADDR, Tx_Buf, 1+1);
    
    return status;
}


int32_t VL53L0X_write_word(uint8_t address, uint8_t index, uint16_t data)
{
    int32_t status = STATUS_OK;
    
    _I2CBuffer[0] = data >> 8;
    _I2CBuffer[1] = data & 0x00FF;

	Tx_Buf[0] = index; 
  
    Tx_Buf[1] = _I2CBuffer[0];
    Tx_Buf[2] = _I2CBuffer[1];
  
    ExtIIC_SendAddr7(VL53L0X_ADDR, Tx_Buf, 2+1);
    
    return status;
}


int32_t VL53L0X_write_dword(uint8_t address, uint8_t index, uint32_t data)
{
    int32_t status = STATUS_OK;
	_I2CBuffer[0] = (data >> 24) & 0xFF;
    _I2CBuffer[1] = (data >> 16) & 0xFF;
    _I2CBuffer[2] = (data >> 8)  & 0xFF;
    _I2CBuffer[3] = (data >> 0 ) & 0xFF;


    Tx_Buf[0] = index;
  
    Tx_Buf[1] = _I2CBuffer[0];
    Tx_Buf[2] = _I2CBuffer[1];
    Tx_Buf[3] = _I2CBuffer[2];  
    Tx_Buf[4] = _I2CBuffer[3];
  
    ExtIIC_SendAddr7(VL53L0X_ADDR, Tx_Buf, 4+1);
    
    return status;
}


int32_t VL53L0X_read_byte(uint8_t address, uint8_t index, uint8_t *pdata)
{
    int32_t status = STATUS_OK;
    Tx_Buf[0] = index;
  
    ExtIIC_SendReceiveAddr7(VL53L0X_ADDR, Tx_Buf, 1, Rx_buf, 1);
  
    memcpy(pdata,Rx_buf,1);
    
    return status;
}


int32_t VL53L0X_read_word(uint8_t address, uint8_t index, uint16_t *pdata)
{
    int32_t status = STATUS_OK;
	Tx_Buf[0] = index;
  
    ExtIIC_SendReceiveAddr7(VL53L0X_ADDR, Tx_Buf, 1, Rx_buf, 2); 
    memcpy(_I2CBuffer,Rx_buf,2);
  
    *pdata = ((uint16_t)_I2CBuffer[0]<<8) + (uint16_t)_I2CBuffer[1];
    
    return status;

}

int32_t VL53L0X_read_dword(uint8_t address, uint8_t index, uint32_t *pdata)
{
    int32_t status = STATUS_OK;
    Tx_Buf[0] = index;
   
    ExtIIC_SendReceiveAddr7(VL53L0X_ADDR, Tx_Buf, 1, Rx_buf, 4); 
    memcpy(_I2CBuffer,Rx_buf,4);
  
    *pdata = ((uint32_t)_I2CBuffer[0]<<24) + ((uint32_t)_I2CBuffer[1]<<16) + ((uint32_t)_I2CBuffer[2]<<8) + (uint32_t)_I2CBuffer[3];
    
    return status;

}

int32_t VL53L0X_platform_wait_us(int32_t wait_us)
{
    os_delay(wait_us/1000);
    
    return STATUS_OK;
}


int32_t VL53L0X_wait_ms(int32_t wait_ms)
{
    os_delay(wait_ms/1000);
    
    return STATUS_OK;
}


int32_t VL53L0X_set_gpio(uint8_t level)
{
    return STATUS_OK;
}


int32_t VL53L0X_get_gpio(uint8_t *plevel)
{
    return STATUS_OK;
}


int32_t VL53L0X_release_gpio(void)
{
    return STATUS_OK;
}

int32_t VL53L0X_cycle_power(void)
{
    return STATUS_OK;
}


int32_t VL53L0X_get_timer_frequency(int32_t *ptimer_freq_hz)
{
    *ptimer_freq_hz = 0;
    
    return STATUS_FAIL;
}


int32_t VL53L0X_get_timer_value(int32_t *ptimer_count)
{
    *ptimer_count = 0;
    
    return STATUS_FAIL;
}

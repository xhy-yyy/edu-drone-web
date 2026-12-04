#include "Commulink.hpp"
#include "Basic.hpp"
#include "FreeRTOS.h"
#include "task.h"
#include "SensorsBackend.hpp"
#include "MeasurementSystem.hpp"
#include "Modes.hpp"
#include "polygon.hpp"
#include "ReceiverBackend.hpp"

struct DriverInfo
{
	uint32_t param;
	Port port;
};

#define IRServoPack_Head1		(0xA5)
#define IRServoPack_Head2		(0x5A)
typedef struct __attribute__((packed)) {
	uint8_t head1;
	uint8_t head2;
	uint8_t cmd;
	uint8_t data[4];
	uint8_t sum;
}IRServoPack;

DriverInfo driver_info;
uint8_t IRServoID = 0;

static void IRServo_Server(void* pvParameters)
{
	driver_info = *(DriverInfo*)pvParameters;
	delete (DriverInfo*)pvParameters;
	
	/*状态机变量*/
		uint8_t rc_count = 0;
		IRServoPack pack;
	/*状态机变量*/
	
	while(1)
	{
		uint8_t r_data;
		if( driver_info.port.read( &r_data, 1, 2, 0.5 ) ) 
		{
//			if(rc_count == 0) {
//				if(r_data == IRServoPack_Head1) {
//					pack.head1 = r_data;
//					++rc_count;
//				} else {
//					rc_count = 0;
//				}
//			} 
//			else if(rc_count == 1) {
//				if(r_data == IRServoPack_Head2) {
//					pack.head2 = r_data;
//					++rc_count;
//				} else {
//					rc_count = 0;
//				}
//			}
//			else if(rc_count == 2) {
//				if(r_data == 0xff) {
//					pack.cmd = r_data;
//					++rc_count;
//				} else {
//					rc_count = 0;
//				}
//			}
		}
	}
}

void IRServo_ControlServo(unsigned char angle) {
	if(driver_info.port.write == 0) {
		return;
	}
	
	IRServoPack pack;
	uint8_t* buff = (uint8_t*)&pack;
	
	pack.head1 = IRServoPack_Head1;
	pack.head2 = IRServoPack_Head2;
	pack.cmd = 0x01;
	pack.data[0] = 0x00;
	pack.data[1] = 0x00;
	pack.data[2] = 0x00;
	pack.data[3] = angle;
	pack.sum = 0;
	for(uint8_t i = 0; i < sizeof(IRServoPack)-1; i++) {
		pack.sum += buff[i];
	}
	
	driver_info.port.write(buff, sizeof(IRServoPack), -1, -1);
}

void IRServo_IRData(unsigned char *data, unsigned char length) {
	if(driver_info.port.write == 0) {
		return;
	}
	if(length != 4) {
		return;
	}
	
	IRServoPack pack;
	uint8_t* buff = (uint8_t*)&pack;
	
	pack.head1 = IRServoPack_Head1;
	pack.head2 = IRServoPack_Head2;
	pack.cmd = 0x02;
	pack.data[0] = data[0];
	pack.data[1] = data[1];
	pack.data[2] = data[2];
	pack.data[3] = data[3];
	pack.sum = 0;
	for(uint8_t i = 0; i < sizeof(IRServoPack)-1; i++) {
		pack.sum += buff[i];
	}
	
	driver_info.port.write(buff, sizeof(IRServoPack), -1, -1);
}

void IRServo_CheckID(void) {
	if(driver_info.port.write == 0) {
		return;
	}

	IRServoPack pack;
	uint8_t* buff = (uint8_t*)&pack;
	
	pack.head1 = IRServoPack_Head1;
	pack.head2 = IRServoPack_Head2;
	pack.cmd = 0xff;
	pack.data[0] = 0x00;
	pack.data[1] = 0x00;
	pack.data[2] = 0x00;
	pack.data[3] = 0x00;
	pack.sum = 0;
	for(uint8_t i = 0; i < sizeof(IRServoPack)-1; i++) {
		pack.sum += buff[i];
	}
	
	driver_info.port.write(buff, sizeof(IRServoPack), -1, -1);
}

static bool IRServo_DriverInit( Port port, uint32_t param )
{
	//波特率115200
	port.SetBaudRate( 115200, 2, 2 );
	DriverInfo* driver_info = new DriverInfo;
	driver_info->param = param;
	driver_info->port = port;
	xTaskCreate( IRServo_Server, "IRServo", 2048, (void*)driver_info, SysPriority_ExtSensor, NULL);
	return true;
}

void init_drv_IRServo()
{
	PortFunc_Register( 108, IRServo_DriverInit );
}
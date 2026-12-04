#include "Commulink.hpp"
#include "Basic.hpp"
#include "FreeRTOS.h"
#include "task.h"
#include "SensorsBackend.hpp"
#include "MeasurementSystem.hpp"
#include "Modes.hpp"
#include "Parameters.hpp"
#include "polygon.hpp"

extern float debug_test[30];

float atage_id_sub = -1;
int blob_count_sub = -1;
OPEMMVMODE sub_openmvmode = atage_mode;	
extern _LineLAB LineLAB;
bool LineLABSetFlag_Sub = false;

struct DriverInfo
{
	uint32_t param;
	Port port;
	uint32_t sensor_key;
};

typedef struct {   
	float apriltag_id;
	float apriltag_tx;
	float apriltag_ty;
	float apriltag_tz;
	float apriltag_rz;
	
	int16_t flow_x_integral;	// X轴从最后一次数据更新到当前更新的位移
	int16_t flow_y_integral;	// Y轴从最后一次数据更新到当前更新的位移
	int32_t distance;	//测距
	uint8_t quality;	//图像质量0到100，30以下数据较差建议舍弃
}__PACKED _Flow;

static const unsigned char packet_ID[2] = { 0xfe , 0x04 };

static void Openmv_Server(void* pvParameters)
{
	DriverInfo driver_info = *(DriverInfo*)pvParameters;
	delete (DriverInfo*)pvParameters;
	
	/*状态机*/
		_Flow  Flow;
		unsigned int rc_counter = 0;
		signed char sum = 0;
	/*状态机*/
	
	double last_hisPit=0, last_hisRol=0;
	TIME lastT;
	double freqH = 0.03;
	while(1)
	{
		uint8_t rdata;
		static OPEMMVMODE temp_openmvmode;
		static uint8_t pack_type = 0;
		if( driver_info.port.read( &rdata, 1, 2, 0.5 ) )
		{
			if(rc_counter == 0) {
				pack_type = 0;
				if(rdata == 0xfe) {
					++rc_counter;
				} else {
					rc_counter = 0;
				}
			}
			else if(rc_counter == 1) {
				if(rdata == 0x04) {		
					++rc_counter;
					pack_type = 1;
					continue;
				} else {
					rc_counter = 0;
				}
			}
			
			if(pack_type == 1) {		//光流MV
				if( rc_counter < 31 )
				{	//接收数据
					( (unsigned char*)&Flow )[ rc_counter - 2 ] = rdata;
					if(rc_counter < 6)
						sum += (signed char)rdata;
					++rc_counter;
				}
				else
				{	//接收包尾
					if( rdata == 0xAA )
					{
						sum = 0 ;
						
						if(sub_openmvmode == blob_mode)
							blob_count_sub = Flow.apriltag_tx;
						else if(sub_openmvmode == atage_mode)
							atage_id_sub = Flow.apriltag_id;
					}
					rc_counter = 0;
				}
			} 
		}
		
		if(temp_openmvmode != sub_openmvmode || LineLABSetFlag_Sub == true) {
			LineLABSetFlag_Sub = false;
			temp_openmvmode = sub_openmvmode;
			//发送指令
			uint8_t wdata[3 + sizeof(_LineLAB)];
			wdata[0] = 0xAA;
			wdata[1] = sub_openmvmode;
			memcpy(&wdata[2], &LineLAB, sizeof(_LineLAB));
			wdata[2 + sizeof(_LineLAB)] = 0xFE;

			driver_info.port.write(wdata, (3 + sizeof(_LineLAB)), -1, -1);
		}
	}
}

static bool Openmv_DriverInit( Port port, uint32_t param )
{
	//波特率115200
	port.SetBaudRate( 115200, 2, 2 );
	
	DriverInfo* driver_info = new DriverInfo;
	driver_info->param = 2;
	driver_info->port = port;
//	driver_info->sensor_key = sensor_key;
	xTaskCreate( Openmv_Server, "Openmv", 1024, (void*)driver_info, SysPriority_ExtSensor, NULL);
	return true;
}

void init_drv_Openmv()
{
	PortFunc_Register( 37, Openmv_DriverInit );
}
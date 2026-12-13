#include "Commulink.hpp"
#include "Basic.hpp"
#include "FreeRTOS.h"
#include "task.h"
#include "SensorsBackend.hpp"
#include "MeasurementSystem.hpp"
#include "Modes.hpp"
#include "polygon.hpp"
#include "ReceiverBackend.hpp"

#include "drv_Uart5.hpp"
#include "drv_Uart7.hpp"

struct DriverInfo
{
	uint32_t param;
	Port port;
};

extern FrameBufferStr ser_pro_recv_frame;
extern Server_Potocal_t g_ser_pro_ctrl;

extern float debug_test[30];

static void Polygon_Server(void* pvParameters)
{
	DriverInfo driver_info = *(DriverInfo*)pvParameters;
	delete (DriverInfo*)pvParameters;
	
	//蓝牙配置
	init_polygon_ble();
	
	/*状态机变量*/
		static uint8_t rc_step1 = 0;	//0：接收包头'A' 'C'
																	//1：接收1字节消息类别
																	//2：接收1字节消息长度
																	//3：接收数据包内容
																	//4：接收2字节校验
		static uint8_t rc_step2 = 0;
	
		#define MAX_SDI_PACKET_SIZE 4*6
		static uint8_t msg_type;
		static uint8_t msg_length;
		ALIGN4 static uint8_t msg_pack[MAX_SDI_PACKET_SIZE];
		static uint8_t sumA;
		static uint8_t sumB;
		
		#define reset_SDI_RC ( rc_step1 = rc_step2 = 0 )
	/*状态机变量*/
	
	uint8_t  car_mode = 0;
	Server_Potocal_t *potocal_ctrl = &g_ser_pro_ctrl;
	//小车的通信模式写死为0即可
	car_mode = 0;
	Ser_Potocal_Init(potocal_ctrl, server_recv_cb, car_mode);
	
	static uint8_t SBUS_RC_State = 0;
	static uint8_t RC_Channel = 0;
	static uint8_t crc_sum = 0;
	
	while( get_Attitude_MSStatus() != MS_Ready ) {
		os_delay(0.01);
	}
	
	static uint8_t rc_step = 0;
	static uint8_t sum = 0;
	static PZStudioPack pack = {0};
	
	while(1)
	{
		uint8_t r_data;
		Dev_Deconnect_Check(0);		//断开检测
		if( driver_info.port.read( &r_data, 1, 2, 0.5 ) ) {
	//		Append_Frame_Buffer(&ser_pro_recv_frame, &r_data, 1);
	//		Write_Uart5(&r_data, 1, -1, -1);
			//PZStudio_Ack(PZStudio_HeartBase);
			
			if(rc_step == 0)
			{
				if(r_data == PZStudioPack_Head1)
				{
					pack.head1 = PZStudioPack_Head1;
					rc_step++;
				}
				else
				{
					rc_step = 0;
				}
			}
			else if(rc_step == 1)
			{
				if(r_data == PZStudioPack_Head2)
				{
					pack.head2 = PZStudioPack_Head2;
					rc_step++;
					sum = 0;
				}
				else
				{
					rc_step = 0;
				}
			}
			else if(rc_step <= 14)
			{
				((uint8_t*)&pack.cmd)[rc_step-2] = r_data;
				rc_step++;
				sum += r_data;
			}
			else 
			{
				if(r_data == sum)
				{
					pack.sum = sum;
					PZStudio_unpack((uint8_t *)&pack, 16);
				}
				
				rc_step = 0;
			}
		}
	}
}

static bool Polygon_DriverInit( Port port, uint32_t param )
{
	//波特率115200
	port.SetBaudRate( 115200, 2, 2 );
	DriverInfo* driver_info = new DriverInfo;
	driver_info->param = param;
	driver_info->port = port;
	xTaskCreate( Polygon_Server, "Polygon", 2048, (void*)driver_info, SysPriority_ExtSensor, NULL);
	return true;
}

void init_drv_Polygon()
{
	PortFunc_Register( 101, Polygon_DriverInit );
	
	RC_CONFIG RCConfig;
	for(int k=0;k<8;k++)
	{
		RCConfig.minRcs[k] = 0;
		RCConfig.scales[k] = 1;
	}
	RCConfig.reflections[0] = 1; 	// 油门
	RCConfig.reflections[1] = 0; 	// 偏航
	RCConfig.reflections[2] = 3; 	// 俯仰
	RCConfig.reflections[3] = 2; 	// 横滚
	RCConfig.reflections[4] = 6;	// 解锁按钮
	RCConfig.reflections[5] = 8;	// 降落按钮
	RCConfig.reflections[6] = 100;// 无定义
	RCConfig.reflections[7] = 100;// 无定义
	ReceiverRegister( "PolygonRC", true, &RCConfig );
}
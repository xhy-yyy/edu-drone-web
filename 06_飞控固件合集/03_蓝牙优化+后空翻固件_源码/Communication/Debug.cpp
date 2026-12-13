#include "Basic.hpp"
#include "FreeRTOS.h"
#include "drv_USB.hpp"
#include "drv_Uart1.hpp"
#include "Sensors.hpp"
#include "MeasurementSystem.hpp"
#include "mavlink.h"
#include "Commulink.hpp"
#include "StorageSystem.hpp"
#include "ControlSystem.hpp"
#include "drv_PWMOUT.hpp"
#include "drv_Uart3.hpp"
float debug_test[50];

static void Debug_task(void* pvParameters)
{
	uint8_t port_id = 0;
	const Port* port = 0;
	while(1)
	{	
		const Port* port = get_CommuPortByPortId(0, &port_id);
		//const Port* port = get_CommuPort(0);
		if(!port)
			continue;
		
//		while(port==0){
//			port = get_CommuPort(port_id);
//			if(port->write!=Write_Uart1 /*&& port->write!=Write_USBD_VCOM*/)
//			{
//				port_id++;
//				port=0;
//			}else{
//				break;
//			}
//		}
		
	


		mavlink_message_t msg_sd;
		
//		if( mavlink_lock_chan(1,0.01) )
//		{
//			mavlink_msg_vfr_hud_pack_chan(
//				1 ,	//system id
//				MAV_COMP_ID_AUTOPILOT1 ,	//component id
//				port_id , 	//chan
//				&msg_sd ,
//				0,0,0,0,0,0
//			);
//			mavlink_msg_to_send_buffer(Write_Uart1, 
//																 Lock_Uart1,
//																 Unlock_Uart1,
//																 &msg_sd, 0, -1);
//			mavlink_unlock_chan(1);
//		}
		extern int aaw[16];
		IMU_Sensor imu;
		GetMagnetometer( 2, &imu, 0.1 );
		if( mavlink_lock_chan(port_id,0.01) )
		{
//			vector3<double> vec;
//			IMU_Sensor sensor;
//			Position_Sensor_Data pos;
//			get_AccelerationNC_filted(&vec);
//			GetPositionSensorData(1,&pos);
//			GetMagnetometer( 2, &sensor );
//			mavlink_msg_debug_vect_pack_chan( 
//				get_CommulinkSysId() ,	//system id
//				get_CommulinkCompId() ,	//component id
//				port_id , 	//chan
//				&msg_sd ,
//				"1" ,	//name
//				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
//				debug_test[0] ,
//				debug_test[1] ,
//				debug_test[2] );
//			mavlink_msg_to_send_buffer(port->write, 
//																 port->lock,
//																 port->unlock,
//																 &msg_sd, 0, -1);
//					
//			Position_Sensor_Data pos2;
//			GetPositionSensorData(default_rtk_sensor_index,&pos);
//			GetPositionSensorData(internal_baro_sensor_index,&pos2);
//			mavlink_msg_debug_vect_pack_chan( 
//				get_CommulinkSysId() ,	//system id
//				get_CommulinkCompId() ,	//component id
//				port_id , 	//chan
//				&msg_sd ,
//				"2" ,	//name
//				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
//				debug_test[0] ,
//				debug_test[1] ,
//				debug_test[2] );
//			mavlink_msg_to_send_buffer(port->write, 
//																 port->lock,
//																 port->unlock,
//																 &msg_sd, 0, -1);
//																 
//			get_AccelerationENU_Ctrl(&vec);


		float sd_volt = 0;
		BatteryInfo batInfo;
		for( uint8_t i=0; i<MAX_BATTERYS; ++i )
		{
			if( getBatteryInfo(i,&batInfo) && batInfo.available>=0 )
			{	//电池可用
					sd_volt = batInfo.totalVoltRaw;
				break;
			}
		}
			
			mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"1" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				debug_test[0] ,
				debug_test[1] ,
				sd_volt );
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);
		
			mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"2" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				debug_test[25] , //光流X
				debug_test[26] , //光流Y
				debug_test[27] );// 激光定高
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);
					
			mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"3" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				debug_test[10] , //光流Y
				debug_test[11] , //光流Y
				debug_test[12] );
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);


			mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"4" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				debug_test[21] ,//openmv误差x
				debug_test[22] ,//openmv误差y
				debug_test[23] );//openmv高度
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);

			mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"5" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				debug_test[13] ,
				debug_test[14] ,
				debug_test[15] );
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);
																 
			mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"6" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				debug_test[28] ,
				debug_test[29] ,
				debug_test[18] );
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);
																 
			 mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"dianji1" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				TIM3->CCR1 ,
				TIM12->CCR1 ,
				TIM15->CCR2 );
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);
		 
		  mavlink_msg_debug_vect_pack_chan( 
				get_CommulinkSysId() ,	//system id
				get_CommulinkCompId() ,	//component id
				port_id , 	//chan
				&msg_sd ,
				"dianji2" ,	//name
				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
				TIM15->CCR1 ,
				0 ,
				0 );
			mavlink_msg_to_send_buffer(port->write, 
																 port->lock,
																 port->unlock,
																 &msg_sd, 0, -1);
																 
//			mavlink_msg_debug_vect_pack_chan( 
//				get_CommulinkSysId() ,	//system id
//				get_CommulinkCompId() ,	//component id
//				port_id , 	//chan
//				&msg_sd ,
//				"5" ,	//name
//				TIME::get_System_Run_Time() * 1e6 , 	//boot ms
//				debug_test[28] ,//避障激光
//				0 ,
//				0 );
//			mavlink_msg_to_send_buffer(port->write, 
//																 port->lock,
//																 port->unlock,
//																 &msg_sd, 0, -1);																 
																 
			mavlink_unlock_chan(port_id);
		}
		
		bool unLocked;
		is_Attitude_Control_Enabled(&unLocked);
		if( unLocked )
		{
			double logbuf[14];
			logbuf[0] = TIM3->CCR1;
			logbuf[1] = TIM12->CCR1;
			logbuf[2] = TIM15->CCR2;
			logbuf[3] = TIM15->CCR1;
			SDLog_Msg_DebugVect( "dianji", logbuf, 4 );
			
			logbuf[0] = debug_test[0];
			logbuf[1] = debug_test[1];
			SDLog_Msg_DebugVect( "lingpian", logbuf, 2 );
		}
		os_delay(0.05);
	}
}

void init_Debug()
{
	xTaskCreate( Debug_task , "Debug" ,800,NULL,SysPriority_UserTask,NULL);
}
#include "Commulink.hpp"
#include "Basic.hpp"
#include "FreeRTOS.h"
#include "task.h"
#include "SensorsBackend.hpp"
#include "MeasurementSystem.hpp"
#include "ControlSystem.hpp"
#include "Modes.hpp"
#include "Parameters.hpp"
#include "polygon.hpp"
#include "StorageSystem.hpp"

extern float debug_test[30];

struct DriverInfo
{
	uint32_t param;
	Port port;
	uint32_t sensor_key;
};
#define VL53L1x_SensorInd  15
uint32_t VL53L1x_sensorkey = 0;

OPEMMVMODE openmvmode = atage_mode;

_LineLAB LineLAB = {
	.Lmin = 0,
	.Lmax = 4,
	.Amin = -36,
	.Amax = 15,
	.Bmin = -30,
	.Bmax = 5
};

bool LineLABSetFlag = false;
_Jpg Jpg = {0};
float atage_id = -1;
int blob_count = 0;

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

void GetOpticalFlowPosition(vector3<double> vel) {
	
}

static void OpticalFlow_Server(void* pvParameters)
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
		static OPEMMVMODE temp_openmvmode = atage_mode;
		static uint8_t pack_type = 0;
		if( driver_info.port.read( &rdata, 1, 2, 0.5 ) )
		{
//			if( rc_counter < 2 )
//			{
//				//接收包头
//				if( rdata != packet_ID[ rc_counter ] )
//					rc_counter = 0;
//				else
//				{
//					++rc_counter;
//					sum = 0;
//				}
//			}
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
				} else if(rdata == 0x05) {
					++rc_counter;
					pack_type = 2;
					memset(&Jpg, 0, sizeof(Jpg));
					Jpg.ready_flag = false;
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
					if( rdata == 0xAA && Flow.quality > 30 )
					{
						sum = 0 ;
						
						atage_id = Flow.apriltag_id;
						
						if(openmvmode == blob_mode)
							blob_count = Flow.apriltag_tx;
						
						ModeMsg msg;
						msg.cmd_type = 1;
						msg.params[0] = Flow.apriltag_id;
						msg.params[1] = Flow.apriltag_tx;
						msg.params[2] = Flow.apriltag_ty;
						msg.params[3] = Flow.apriltag_tz;
						msg.params[4] = Flow.apriltag_rz;
						
						debug_test[20] = msg.params[0];		//id
//						debug_test[21] = msg.params[1];		//Tx
//						debug_test[22] = msg.params[2];		//Ty
//						debug_test[23] = msg.params[3];		//Tz
						debug_test[24] = msg.params[4];		//Rz
						
						double logbuf[5];
						logbuf[0] = msg.params[0];
						logbuf[1] = msg.params[1];
						logbuf[2] = msg.params[2];
						logbuf[3] = msg.params[3];
						logbuf[4] = msg.params[4];
						SDLog_Msg_DebugVect( "openmv", logbuf, 5 );
				
						Quaternion quat;
						get_history_AirframeQuatY(&quat, 0.1);
						double roll = quat.getRoll();
						double pitch = quat.getPitch();

						//读取模式配置
						ModeFuncCfg MFunc_cfg;
						ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
						
						//倾角补偿
						double fix_y = -1*MFunc_cfg.openmv_compensation_ratio[0]* (msg.params[3] * tan((roll)));
						double fix_x = MFunc_cfg.openmv_compensation_ratio[0]* (msg.params[3] * tan((pitch)));
						
						double err_x = msg.params[2] + MFunc_cfg.openmv_offset_y_100[0];
						double err_y = -(msg.params[1] + MFunc_cfg.openmv_offset_x_100[0]);
						
						double error_x = err_x - fix_x;
						double error_y = err_y - fix_y;
						
						debug_test[13] = fix_x;
						debug_test[14] = fix_y;
						debug_test[15] = err_x;
						
						debug_test[21] = err_y;	
						debug_test[22] = error_x;		//Tz
						debug_test[23] = error_y;		//Rz
						
						SendMsgToMode( msg, 0 );

						//获取高度
						double laserDist = (double)Flow.distance / 10;
						double height = laserDist;
						vector3<double> position;
						
						//获取角速度
//						vector3<double> AngularRate;
//						get_AngularRate_Ctrl( &AngularRate );
						//获取倾角
						Quaternion quat_flow;
						get_Airframe_quat( &quat_flow );
						double lean_cosin = quat_flow.get_lean_angle_cosin();
						
						// 补偿激光高度数据
						height *= lean_cosin;
						position.z = height;
						
						double integral_time = lastT.get_pass_time_st();
						if( integral_time > 0.1 )
							integral_time = 0.1;
						freqH += 0.05*( integral_time - freqH );
						double freq = 1.0 / freqH;
						
						//历史姿态
						Quaternion hisQuat;
						get_history_AirframeQuatY(&hisQuat, MFunc_cfg.openmv_delay[0]);
						double hisRol = hisQuat.getRoll();
						double hisPit = hisQuat.getPitch();
						double rateRol = constrain( freq*( hisRol - last_hisRol ), degree2rad(300.0) );
						double ratePit = constrain( freq*( hisPit - last_hisPit ), degree2rad(300.0) );
						last_hisRol = hisRol;
						last_hisPit = hisPit;
						
						//补偿光流
						vector3<double> vel;
						//#define OKp 460
						double rotation_compensation_x = -constrain( ratePit , 450000.0 );
						double rotation_compensation_y = constrain(  rateRol , 450000.0 );			

						//求积分时间
						extern float debug_test[30];
						debug_test[4] = integral_time * 1000;
						//特技翻滚及0.3s缓冲期内暂停融合光流与定高激光，防止倒扣/高速旋转产生虚假速度与高度跳变
						if( !is_FlipModeActive() && height>=0 && height < 390 )
						{
							double temp_flow_x, temp_flow_y;
							double flow_x, flow_y;
							temp_flow_x = -Flow.flow_x_integral;
							temp_flow_y = Flow.flow_y_integral;
							switch(driver_info.param)
							{
								case 0:
								default:
								{
									flow_x = temp_flow_x;
									flow_y = temp_flow_y;
									break;
								}
								case 1:
								{
									flow_x = temp_flow_y;
									flow_y = -temp_flow_x;
									break;
								}
								case 2:
								{
									flow_x = -temp_flow_x;
									flow_y = -temp_flow_y;
									break;
								}
								case 3:
								{
									flow_x = -temp_flow_y;
									flow_y = temp_flow_x;
									break;
								}
							}
							
//							debug_test[25] += ( flow_x - rotation_compensation_x ) * (1.0/OKp) * ( 1 + height );
//							debug_test[26] += ( flow_y - rotation_compensation_y ) * (1.0/OKp) * ( 1 + height );
//							debug_test[27] = position.z;
							
							double distance_ratio_x = MFunc_cfg.openmv_distance_ratio_x[0];
							double distance_ratio_y = MFunc_cfg.openmv_distance_ratio_y[0];
							
//							/*** 旧版光流  ***/
//							if(height>120){
//								// 高度超过1.2米，distance_ratio_x需+=0.2
//								distance_ratio_x += 0.2; //1.1;
//								distance_ratio_y += 0.12;
//							}
//							/*** 旧版光流  ***/
							
							
							double okp = MFunc_cfg.openmv_okp[0];
							vel.x = ( flow_x*freq/okp - rotation_compensation_x ) * ( 1 + laserDist ) * distance_ratio_x;
							vel.y = ( flow_y*freq/okp - rotation_compensation_y ) * ( 1 + laserDist ) * distance_ratio_y;
							debug_test[25] = flow_x*freq/okp;
							debug_test[26] = rotation_compensation_x;
							debug_test[27] = flow_x;
							
							debug_test[10] = flow_y;
							debug_test[11] = laserDist;
							debug_test[12] = rotation_compensation_y;
							
							double logbuf[3];
							logbuf[0] = flow_x;
							logbuf[1] = flow_y;
							logbuf[2] = laserDist;
							SDLog_Msg_DebugVect( "OpticalFlow", logbuf, 3 );
							
//							if(height<3)
//								height=3;
//							double dpi = 100 * 11.94 / height;
//							double dis_per_pixel = 2.54/dpi; // cm
//							//double compensation_x = tan(hisPit)*height; // cm
//							//double compensation_y = tan(hisRol)*height; // cm
//							vel.x = (flow_x*dis_per_pixel*0.01*freq - rotation_compensation_x)* ( 1 + laserDist );
//							vel.y = (flow_y*dis_per_pixel*0.01*freq - rotation_compensation_y)* ( 1 + laserDist );
//							debug_test[25] = flow_x*dis_per_pixel*0.01*freq;
//							debug_test[26] = rotation_compensation_x;
//							debug_test[27] = flow_y*dis_per_pixel*0.01*freq;							
//							debug_test[10] = rotation_compensation_y;
							
							PositionSensorUpdateVel( default_optical_flow_index,driver_info.sensor_key, vel , true, freqH );
							PositionSensorUpdatePosition( VL53L1x_SensorInd, VL53L1x_sensorkey, position, true, freqH ); 
						}
					}
					rc_counter = 0;
				}
			} 
			else if (pack_type == 2) {		//拍照
				if(rc_counter < 6) {
					( (unsigned char*)&Jpg.size )[ rc_counter - 2 ] = rdata;
					++rc_counter;
					if(Jpg.size > JPG_MAXSIZE) {
						rc_counter = 0;
						openmvmode = atage_mode;
						continue;
					}
				} else if(rc_counter < (6 + (int)Jpg.size)) {
					( (unsigned char*)&(Jpg.buff) )[ rc_counter - 6 ] = rdata;
					++rc_counter;
				} else {
					if( rdata == 0xAA ) {
						Jpg.ready_flag = true;
					}
					rc_counter = 0;
					openmvmode = atage_mode;
				}
			}
			
		}
		
		if(temp_openmvmode != openmvmode || LineLABSetFlag == true) {
			LineLABSetFlag = false;
			temp_openmvmode = openmvmode;
			//发送指令
			uint8_t wdata[3 + sizeof(_LineLAB)];
			wdata[0] = 0xAA;
			wdata[1] = openmvmode;
			memcpy(&wdata[2], &LineLAB, sizeof(_LineLAB));
			wdata[2 + sizeof(_LineLAB)] = 0xFE;

			driver_info.port.write(wdata, (3 + sizeof(_LineLAB)), -1, -1);
		}
	}
}

static bool OpticalFlow_Laser_ACFLY_DriverInit( Port port, uint32_t param )
{
	//读取模式配置
	ModeFuncCfg MFunc_cfg;
	ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
	//波特率115200
	port.SetBaudRate( 115200, 2, 2 );
	//注册传感器
	uint32_t sensor_key = PositionSensorRegister( default_optical_flow_index , \
																			"LaserACFLY" ,\
																			Position_Sensor_Type_RelativePositioning , \
																			Position_Sensor_DataType_v_xy_nAC , \
																			Position_Sensor_frame_BodyHeading , \
																			MFunc_cfg.openmv_delay[0], 100);
	
	//注册传感器
	VL53L1x_sensorkey = PositionSensorRegister( VL53L1x_SensorInd , \
													"VL53L1" ,\
													Position_Sensor_Type_RangePositioning , \
													Position_Sensor_DataType_s_z , \
													Position_Sensor_frame_ENU , \
													MFunc_cfg.openmv_delay[0] , //延时
													0 ,	//xy信任度
													0 //z信任度
													) ;
	
	if((sensor_key==0) || (VL53L1x_sensorkey==0))
		return false;
	
//	if((VL53L1x_sensorkey==0))
//		return false;
	
	DriverInfo* driver_info = new DriverInfo;
	driver_info->param = 2;
	driver_info->port = port;
	driver_info->sensor_key = sensor_key;
	xTaskCreate( OpticalFlow_Server, "OptFlowLaserACFLY", 1024, (void*)driver_info, SysPriority_ExtSensor, NULL);
	return true;
}

void init_drv_OpticalFlow_Laser_ACFLY()
{
	PortFunc_Register( 36, OpticalFlow_Laser_ACFLY_DriverInit );
}
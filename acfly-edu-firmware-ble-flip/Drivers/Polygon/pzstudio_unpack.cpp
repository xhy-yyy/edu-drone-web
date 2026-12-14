#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "FreeRTOS.h"

#include "polygon.hpp"
#include "ControlSystem.hpp"
#include "pzstudio_unpack.hpp"
#include "Modes.hpp"
#include "MeasurementSystem.hpp"
#include "ControlSystem.hpp"
#include "Sensors.hpp"
#include "Commulink.hpp"
#include "Parameters.hpp"

#include "drv_Uart5.hpp"
#include "drv_Uart7.hpp"
#include "drv_Uart8.hpp"
#include "drv_PWMOut.hpp"
#include "drv_IRServo.hpp"

extern OPEMMVMODE openmvmode;
extern OPEMMVMODE sub_openmvmode;
extern _Jpg Jpg;
extern _LineLAB LineLAB;
extern bool LineLABSetFlag;
extern bool LineLABSetFlag_Sub;
extern float atage_id;
extern float atage_id_sub;
extern int blob_count;
extern int blob_count_sub;
static int current_position_z = 0;

PZStudioPack AckPack = {		
	.head1 = PZStudioPack_Head1,
	.head2 = PZStudioPack_Head2,
	.cmd = 0,
	.data = {0},
	.sum = 0
};

PZStudioHeartBasePack HeartBaseAckPack = {
	.head1 = PZStudioPack_Head1,
	.head2 = PZStudioPack_Head2,
	.cmd = PZStudio_HeartBase,
	.data = {0},
	.sum = 0
};

#define PIC_PackSize		(128)
typedef struct __attribute__((packed)) {
	uint8_t head1;
	uint8_t head2;
	uint8_t cmd;
	uint8_t	count;
	uint16_t lenth;
//	uint8_t data[PIC_PackSize];
	uint16_t sum;
	uint8_t end;
}PZStudioPICPack;

static void PZStudio_SendPIC(uint8_t *buff, uint8_t count, uint32_t lenth) {
	PZStudioPICPack pic;
	uint16_t sum = 0;
	
	pic.head1 = PZStudioPack_Head1;
	pic.head2 = PZStudioPack_Head2;
	pic.cmd = PZStudio_Picture;
	pic.count = count;
	pic.lenth = lenth;
	pic.sum = PZStudioPack_End;
	
	//计算校验和
	uint8_t *pic_buff = (uint8_t *)&pic.cmd;
	uint8_t *jpg_buff = buff + (count * PIC_PackSize);
	for(int i = 0; i < 4; i++) {
		sum += pic_buff[i];
	}
	for(int i = 0; i < lenth; i++) {
		sum += jpg_buff[i];
	}
	pic.sum = sum;
	
	//发送数据
	Write_Uart7((uint8_t*)&pic, 6, -1, -1);
	Write_Uart7(buff + (count * PIC_PackSize), lenth, -1, -1);
	Write_Uart7((uint8_t*)&(pic.sum), 3, -1, -1);
}

void PZStudio_AckFindAtage(uint8_t data) {
	AckPack.cmd = (uint8_t)PZStudio_FindAtage;	
	AckPack.data[0] = data;
	Write_Uart7((uint8_t*)&AckPack, sizeof(AckPack), -1, -1);
}

void PZStudio_Ack(PZStudioCMD cmd, uint8_t data) 
{
	if(cmd != PZStudio_HeartBase) 
	{
		AckPack.cmd = (uint8_t)cmd;	
		
		uint8_t sum = 0;
		AckPack.data[0] = data;
		uint8_t *data = (uint8_t *)&AckPack.cmd;
		for(uint8_t i = 0; i < 13; i++)
			sum += data[i];
		AckPack.sum = sum;
		
		Write_Uart7((uint8_t*)&AckPack, sizeof(AckPack), -1, -1);
	} 
	else 
	{
		//获取电压
		float mainBatVoltBeforeTakeOff = 0;
		float mainBatVolt = 0;
		getCurrentBatteryTotalVoltRawFilted(&mainBatVolt);
		HeartBaseAckPack.data[0] = mainBatVolt;		//电池电压
		
		Position_Sensor spl06_sensor;
		if( GetPositionSensor( internal_baro_sensor_index, &spl06_sensor )) {
			if(spl06_sensor.data.available){
				HeartBaseAckPack.data[1] = spl06_sensor.data.position.z;		//气压高度
			}
		}
		
		Position_Sensor OpticalFlow_vel;
		GetPositionSensor( default_optical_flow_index, &OpticalFlow_vel );
		if(OpticalFlow_vel.data.available) {
			HeartBaseAckPack.data[2] = OpticalFlow_vel.data.velocity.x;		//光流x
			HeartBaseAckPack.data[3] = OpticalFlow_vel.data.velocity.y;		//光流y
		}
		
		Position_Sensor OpticalFlowLaser_sensor;
		GetPositionSensor( 15, &OpticalFlowLaser_sensor );
		if(OpticalFlowLaser_sensor.data.available) {
			HeartBaseAckPack.data[4] = OpticalFlowLaser_sensor.data.position.z;		//定高激光
		}
		
		Position_Sensor ultrasonic_sensor;
		GetPositionSensor( 14, &ultrasonic_sensor );
	//	if(ultrasonic_sensor.data.available) {
			HeartBaseAckPack.data[5] = ultrasonic_sensor.data.position.z;		//避障激光
	//	}
		
		IMU_Sensor sensor;
		GetAccelerometer( get_current_use_IMUAccelerometer(), &sensor );
		HeartBaseAckPack.data[6] = sensor.data.x;		//加速度x
		HeartBaseAckPack.data[7] = sensor.data.y;		//加速度y
		HeartBaseAckPack.data[8] = sensor.data.z;		//加速度z
		
		GetAccelerometer( get_current_use_IMUGyroscope(), &sensor );
		HeartBaseAckPack.data[9] = sensor.data.x;		//陀螺仪x
		HeartBaseAckPack.data[10] = sensor.data.y;		//陀螺仪y
		HeartBaseAckPack.data[11] = sensor.data.z;		//陀螺仪z
		
		if(openmvmode != atage_mode)
			HeartBaseAckPack.data[12] = -1;		//二维码ID
		else 
			HeartBaseAckPack.data[12] = atage_id;		//二维码ID
		
		ModeFuncCfg MFunc_cfg;
		ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );	
		
		HeartBaseAckPack.data[13] = MFunc_cfg.openmv_offset_x_100[0];
		HeartBaseAckPack.data[14] = MFunc_cfg.openmv_offset_y_100[0];
		
		//前MV
		if(sub_openmvmode == atage_mode)
			HeartBaseAckPack.data[15] = atage_id_sub;
		else if(sub_openmvmode == blob_mode)
			HeartBaseAckPack.data[15] = blob_count_sub;
		else 
			HeartBaseAckPack.data[15] = -1;
		
		HeartBaseAckPack.data[16] = blob_count;
		
		uint8_t sum = 0;
		uint8_t *data = (uint8_t *)&HeartBaseAckPack.cmd;
		for(uint8_t i = 0; i < 69; i++)
			sum += data[i];
		HeartBaseAckPack.sum = sum;
		
		Write_Uart7((uint8_t*)&HeartBaseAckPack, sizeof(HeartBaseAckPack), -1, -1);
	}
}

/* 响应指令请用 ser_pro_task.hpp文件里面的Pz_Studio_ACK函数
   将需要发送的内容和长度直接传到参数即可
*/
/* data0 是帧头，即0XAA*/

static uint16_t flyspeed = 30;
	
uint32_t pic_packnum = 0;
uint32_t pic_packcount = 0;
uint32_t pic_packremain = 0;
static TIME pictureWaitAckTime;

// 蓝牙连接密码与自定义广播名持久化配置（与 Modes.cpp 中 BleSec 参数组严格对齐，必须 8 字节对齐供 ReadParamGroup STRD 访问）
struct __attribute__((aligned(8))) BleSecRuntimeCfg
{
	uint32_t pin_set[2];
	uint32_t pin_code[2];
	uint32_t pin_len[2];
	uint32_t name_set[2];
	uint32_t name_w0[2];
	uint32_t name_w1[2];
	uint32_t name_w2[2];
};
static_assert(sizeof(BleSecRuntimeCfg) == 7 * sizeof(uint64_t), "BleSecRuntimeCfg size mismatch");

__attribute__((aligned(8))) static BleSecRuntimeCfg bleSecCfg = {0};
static bool bleSecLoaded = false;
static bool bleSessionAuthed = false;
static TIME bleLastPktTime;

// 虚拟键盘遥控 0x27 共享状态（带 350ms 断链看门狗，断连或失焦自动归零悬停）
static volatile bool vrcActive = false;
static volatile double vrcVxFwd = 0.0;
static volatile double vrcVyLeft = 0.0;
static volatile double vrcVzUp = 0.0;
static volatile double vrcYawRadS = 0.0;
static TIME vrcLastTime;

bool PZStudio_GetVirtualRC(double* vx_fwd, double* vy_left, double* vz_up, double* yaw_rad_s, double* age_s)
{
	if( !vrcActive )
		return false;
	double dt = vrcLastTime.get_pass_time();
	if( vx_fwd )    *vx_fwd    = vrcVxFwd;
	if( vy_left )   *vy_left   = vrcVyLeft;
	if( vz_up )     *vz_up     = vrcVzUp;
	if( yaw_rad_s ) *yaw_rad_s = vrcYawRadS;
	if( age_s )     *age_s     = dt;
	return true;
}

void PZStudio_ResetVirtualRC(void)
{
	vrcActive = false;
	vrcVxFwd = 0.0;
	vrcVyLeft = 0.0;
	vrcVzUp = 0.0;
	vrcYawRadS = 0.0;
}

static void PZStudio_SendRaw(PZStudioCMD cmd, const uint8_t payload[12])
{
	PZStudioPack resp;
	resp.head1 = PZStudioPack_Head1;
	resp.head2 = PZStudioPack_Head2;
	resp.cmd = (uint8_t)cmd;
	memcpy(resp.data, payload, 12);
	uint8_t sum = 0;
	uint8_t *raw = (uint8_t *)&resp.cmd;
	for( uint8_t i = 0; i < 13; ++i )
		sum += raw[i];
	resp.sum = sum;
	Write_Uart7((uint8_t*)&resp, sizeof(resp), -1, -1);
}

static void bleSecEnsureLoaded()
{
	if( !bleSecLoaded )
	{
		memset(&bleSecCfg, 0, sizeof(bleSecCfg));
		if( ReadParamGroup("BleSec", (uint64_t*)&bleSecCfg, 0, 0.1) == PR_OK )
			bleSecLoaded = true;
	}
}

static bool bleParsePinDigits(const uint8_t* digits, uint8_t len, uint32_t* outCode)
{
	if( len < 4 || len > 6 )
		return false;
	uint32_t val = 0;
	for( uint8_t i = 0; i < len; ++i )
	{
		if( digits[i] < '0' || digits[i] > '9' )
			return false;
		val = val * 10u + (uint32_t)(digits[i] - '0');
	}
	*outCode = val;
	return true;
}

static bool bleIsValidNameChar(uint8_t c)
{
	return (c >= '0' && c <= '9') ||
	       (c >= 'A' && c <= 'Z') ||
	       (c >= 'a' && c <= 'z') ||
	       c == '-' || c == '_';
}

static void bleSendAuthReply(uint8_t subcmd, uint8_t result)
{
	uint8_t p[12] = {0};
	uint8_t pinSet = (bleSecCfg.pin_set[0] != 0) ? 1 : 0;
	uint8_t authed = (!pinSet || bleSessionAuthed) ? 1 : 0;
	uint8_t nameSet = (bleSecCfg.name_set[0] != 0) ? 1 : 0;
	p[0] = subcmd;
	p[1] = result;
	p[2] = pinSet;
	p[3] = authed;
	p[4] = nameSet;
	PZStudio_SendRaw(PZStudio_BleAuth, p);
}

void PZStudio_unpack(uint8_t *data, int len) {
	PZStudioPack *pack = (PZStudioPack *)data;
//	if(pack->cmd != PZStudio_HeartBase)
//		Write_Uart5(data, len, -1, -1);
	if((pack->head1 == PZStudioPack_Head1) && (pack->head2 == PZStudioPack_Head2)) 
	{
		bleSecEnsureLoaded();

		bool inFlightNow = false;
		get_is_inFlight(&inFlightNow);
		if( bleSecCfg.pin_set[0] != 0 && bleSessionAuthed && !inFlightNow && bleLastPktTime.get_pass_time() > 6.0 )
		{	// 未起飞且空闲超过 6 秒自动上锁，防止前一台设备异常断连后新设备免密接入
			bleSessionAuthed = false;
		}
		bleLastPktTime = TIME::now();

		// 0xE1 蓝牙密码鉴权与设置（单包结构化回复，不触发默认 0x00 回显）
		if( pack->cmd == PZStudio_BleAuth )
		{
			uint8_t subcmd = pack->data[0];
			if( subcmd == 0x01 )
			{	// 查询锁状态；data[1]==1 表示新连接握手，先重置会话锁要求重新校验
				if( pack->data[1] == 0x01 && !inFlightNow )
					bleSessionAuthed = false;
				// 从参数表刷新一次，确保地面站清零密码后可即时生效（静态 8 字节对齐缓冲，避免栈上非对齐 STRD 异常）
				__attribute__((aligned(8))) static BleSecRuntimeCfg latest;
				memset(&latest, 0, sizeof(latest));
				if( ReadParamGroup("BleSec", (uint64_t*)&latest, 0, 0.05) == PR_OK )
				{
					bleSecCfg = latest;
					bleSecLoaded = true;
				}
				bleSendAuthReply(0x01, 0x01);
			}
			else if( subcmd == 0x02 )
			{	// 验证密码解锁
				if( bleSecCfg.pin_set[0] == 0 )
				{
					bleSessionAuthed = true;
					bleSendAuthReply(0x02, 0x01);
				}
				else
				{
					uint8_t pinLen = pack->data[1];
					uint32_t code = 0;
					if( bleParsePinDigits(&pack->data[2], pinLen, &code) &&
					    pinLen == (uint8_t)bleSecCfg.pin_len[0] &&
					    code == bleSecCfg.pin_code[0] )
					{
						bleSessionAuthed = true;
						bleSendAuthReply(0x02, 0x01);
					}
					else
					{
						bleSessionAuthed = false;
						bleSendAuthReply(0x02, 0x02); // 密码错误
					}
				}
			}
			else if( subcmd == 0x03 )
			{	// 设置 / 修改 / 清除密码（data[1]==0 清除，4..6 为新密码长度）
				if( bleSecCfg.pin_set[0] != 0 && !bleSessionAuthed )
				{
					bleSendAuthReply(0x03, 0x03); // 未鉴权禁止改密
				}
				else
				{
					uint8_t newLen = pack->data[1];
					if( newLen == 0 )
					{
						bleSecCfg.pin_set[0] = 0;
						bleSecCfg.pin_code[0] = 0;
						bleSecCfg.pin_len[0] = 0;
						bleSessionAuthed = true;
						UpdateParamGroup("BleSec", (uint64_t*)&bleSecCfg, 0, sizeof(bleSecCfg)/8, true, 0.3);
						bleSendAuthReply(0x03, 0x01);
					}
					else
					{
						uint32_t newCode = 0;
						if( !bleParsePinDigits(&pack->data[2], newLen, &newCode) )
						{
							bleSendAuthReply(0x03, 0x04); // 参数不合法
						}
						else
						{
							bleSecCfg.pin_set[0] = 1;
							bleSecCfg.pin_code[0] = newCode;
							bleSecCfg.pin_len[0] = newLen;
							bleSessionAuthed = true; // 设置密码的当前设备保持已认证
							UpdateParamGroup("BleSec", (uint64_t*)&bleSecCfg, 0, sizeof(bleSecCfg)/8, true, 0.3);
							bleSendAuthReply(0x03, 0x01);
						}
					}
				}
			}
			else if( subcmd == 0x05 )
			{	// 主动注销会话（断开连接前锁定）
				bleSessionAuthed = false;
				bleSendAuthReply(0x05, 0x01);
			}
			else if( subcmd == 0x06 )
			{	// 物理防误触重置密码：必须地面未解锁 + 机身倒扣(倾角>120°, lean_cos<-0.5) + 10 个 '0' 确认码
				bool att_ena = false;
				is_Attitude_Control_Enabled(&att_ena, 0.02);
				if( inFlightNow || att_ena )
				{
					bleSendAuthReply(0x06, 0x05); // 已解锁或飞行中禁止重置
				}
				else
				{
					bool code_ok = (pack->data[1] == 10);
					for( uint8_t i = 0; code_ok && i < 10; ++i )
					{
						if( pack->data[2 + i] != '0' )
							code_ok = false;
					}
					if( !code_ok )
					{
						bleSendAuthReply(0x06, 0x04); // 重置口令无效
					}
					else
					{
						Quaternion q;
						bool att_ok = get_AirframeY_quat(&q, 0.02);
						if( !att_ok )
							att_ok = get_Attitude_quat(&q, 0.02);
						double lean_cos = att_ok ? q.get_lean_angle_cosin() : 1.0;
						if( lean_cos >= -0.50 )
						{
							bleSendAuthReply(0x06, 0x06); // 机身未倒扣，拒绝远程重置
						}
						else
						{
							bleSecCfg.pin_set[0] = 0;
							bleSecCfg.pin_code[0] = 0;
							bleSecCfg.pin_len[0] = 0;
							bleSessionAuthed = true;
							UpdateParamGroup("BleSec", (uint64_t*)&bleSecCfg, 0, sizeof(bleSecCfg)/8, true, 0.3);
							sendLedSignal(LEDSignal_Continue1);
							bleSendAuthReply(0x06, 0x01); // 重置并清除密码成功
						}
					}
				}
			}
			else
			{
				bleSendAuthReply(subcmd, 0x04);
			}
			return;
		}

		// 0xE2 自定义蓝牙广播名（PZ-<suffix>，len=0 恢复出厂默认）
		if( pack->cmd == PZStudio_BleRename )
		{
			uint8_t resp[12] = {0};
			if( bleSecCfg.pin_set[0] != 0 && !bleSessionAuthed )
			{
				resp[0] = 0x03; // 未鉴权
				PZStudio_SendRaw(PZStudio_BleRename, resp);
				return;
			}
			if( inFlightNow )
			{
				resp[0] = 0x05; // 飞行中禁止重启蓝牙模块
				PZStudio_SendRaw(PZStudio_BleRename, resp);
				return;
			}
			uint8_t nameLen = pack->data[0];
			if( nameLen > 11 )
			{
				resp[0] = 0x04;
				PZStudio_SendRaw(PZStudio_BleRename, resp);
				return;
			}
			char suffix[12] = {0};
			for( uint8_t i = 0; i < nameLen; ++i )
			{
				if( !bleIsValidNameChar(pack->data[1 + i]) )
				{
					resp[0] = 0x04;
					PZStudio_SendRaw(PZStudio_BleRename, resp);
					return;
				}
				suffix[i] = (char)pack->data[1 + i];
			}
			suffix[nameLen] = '\0';

			bleSecCfg.name_set[0] = (nameLen > 0) ? 1 : 0;
			bleSecCfg.name_w0[0] = 0;
			bleSecCfg.name_w1[0] = 0;
			bleSecCfg.name_w2[0] = 0;
			if( nameLen > 0 )
			{
				uint8_t raw[12] = {0};
				memcpy(raw, suffix, nameLen);
				memcpy(&bleSecCfg.name_w0[0], raw + 0, 4);
				memcpy(&bleSecCfg.name_w1[0], raw + 4, 4);
				memcpy(&bleSecCfg.name_w2[0], raw + 8, 4);
			}
			UpdateParamGroup("BleSec", (uint64_t*)&bleSecCfg, 0, sizeof(bleSecCfg)/8, true, 0.3);

			resp[0] = 0x01; // 成功
			resp[1] = (uint8_t)bleSecCfg.name_set[0];
			PZStudio_SendRaw(PZStudio_BleRename, resp);
			// 等待上位机收到确认并主动断开 BLE 后，再下发 KT6368A 改名与复位指令
			os_delay(0.45);
			apply_polygon_ble_name(suffix);
			return;
		}

		// 若已启用连接密码且当前连接未通过验证：拦截一切控制/飞行指令（仅放行心跳与飞行中急停）
		if( bleSecCfg.pin_set[0] != 0 && !bleSessionAuthed )
		{
			bool allowWhileLocked = (pack->cmd == PZStudio_HeartBase) ||
			                        (pack->cmd == PZStudio_lock && inFlightNow);
			if( !allowWhileLocked )
			{
				bleSendAuthReply(0x00, 0x03);
				return;
			}
		}

		if(pack->cmd != PZStudio_PictureSend && pack->cmd != PZStudio_VirtualRC)
			PZStudio_Ack((PZStudioCMD)pack->cmd, 0);
		
		switch(pack->cmd) 
		{		//cmd处理
			case PZStudio_HeartBase: {	//心跳包
				PZStudio_Ack(PZStudio_HeartBase, 0);
				break;
			}
			case PZStudio_Unlock: {		//无人机解锁怠速
				openmvmode = atage_mode;
				
				ModeMsg msg;
				msg.cmd = MAV_CMD_COMPONENT_ARM_DISARM;
				msg.cmd_type = 4;
				msg.params[0] = 1;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_Picture: {	//拍照保存到C盘	
				openmvmode = picture_mode;
				
				uint32_t pic_over_count = 0;
				do {	//等待接收Openmv照片数据 
					os_delay(0.01);
					pic_over_count ++;
					
					if(pic_over_count >= 800)
					{
						pic_over_count = 0;
						//LineLABSetFlag = true;
						
						//拍照失败
						PZStudioPack tempack;
						tempack.head1 = PZStudioPack_Head1;
						tempack.head2 = PZStudioPack_Head2;
						tempack.data[0] = 0xff;
						tempack.sum = PZStudioPack_End;
						tempack.cmd = (uint8_t)PZStudio_PictureSend;	
						Write_Uart7((uint8_t*)&tempack, sizeof(tempack), -1, -1);
						return ;
					}
				} while(Jpg.ready_flag != true);
				
				pic_packcount = 0;
				pic_packnum = (uint32_t)Jpg.size / PIC_PackSize;
				pic_packremain = (uint32_t)Jpg.size % PIC_PackSize;
				
				//发送第一个包
				pictureWaitAckTime = TIME::now();
				if(pic_packcount != pic_packnum) {
					PZStudio_SendPIC(Jpg.buff, pic_packcount, PIC_PackSize);
				}
				else {
					PZStudio_SendPIC(Jpg.buff, pic_packcount, pic_packremain);
				}
				break;
			}
			case PZStudio_PictureSend: {	//收到图片数据确认
				if(pack->data[0] == pic_packcount) {
					pictureWaitAckTime = TIME::now();
					
					if(pack->data[1] == 0) {	//校验通过
						pic_packcount++;
						
						if(pic_packcount <= pic_packnum - 1) {
							PZStudio_SendPIC(Jpg.buff, pic_packcount, PIC_PackSize);
						} else if (pic_packcount == pic_packnum) {
							PZStudio_SendPIC(Jpg.buff, pic_packcount, pic_packremain);
						} else {
							PZStudio_Ack(PZStudio_PictureSend, 1);		//发送完成
							Jpg.ready_flag = false;
						}
					} else {		//重发
						if(pic_packcount <= pic_packnum - 1) {
							PZStudio_SendPIC(Jpg.buff, pic_packcount, PIC_PackSize);
						} else if (pic_packcount == pic_packnum) {
							PZStudio_SendPIC(Jpg.buff, pic_packcount, pic_packremain);
						}
					}
				}
				break;
			}
			case PZStudio_FindLine: {	//向 前/后/左/右 循线飞行
				openmvmode = line_mode;
				uint8_t div = pack->data[3];
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 8;	
				msg.params[0] = flyspeed;	
				msg.params[1] = div;
				SendMsgToMode( msg, 1 );
				
				PZStudio_Ack(PZStudio_FindLine, 1);
				break;
			}
			case PZStudio_StopFineLine: {	//停止巡线
				openmvmode = atage_mode;
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 0;	
				SendMsgToMode( msg, 1 );
				PZStudio_Ack(PZStudio_StopFineLine, 1);
				break;
			}
			case PZStudio_SetFindLineLAB: {	//设置巡线LAB阈值
				int16_t Lmin = (pack->data[0] << 8) | pack->data[1];
				int16_t Lmax = (pack->data[2] << 8) | pack->data[3];
				int16_t Amin = (pack->data[4] << 8) | pack->data[5];
				int16_t Amax = (pack->data[6] << 8) | pack->data[7];
				int16_t Bmin = (pack->data[8] << 8) | pack->data[9];
				int16_t Bmax = (pack->data[10] << 8) | pack->data[11];
				
				LineLAB.Lmax = Lmax;
				LineLAB.Lmin = Lmin;
				LineLAB.Amax = Amax;
				LineLAB.Amin = Amin;
				LineLAB.Bmax = Bmax;
				LineLAB.Bmin = Bmin;
				
				LineLABSetFlag = true;
				LineLABSetFlag_Sub = true;
				PZStudio_Ack(PZStudio_SetFindLineLAB, 1);
				break;
			}
			case PZStudio_FindAtage: {	//定点当前标签 高度--cm
				openmvmode = atage_mode;
				uint16_t height = (pack->data[0] << 8) | pack->data[1];
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 7;	
				msg.params[0] = flyspeed;
				msg.params[1] = height;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_ChangeMode: {	//切换下mv为--模式	常规:04/二维码:01/颜色定位:02/循线:03/特殊标志:05
				if(pack->data[0] == 1) {
					openmvmode = atage_mode;
				} else if(pack->data[0] == 3) {
					openmvmode = line_mode;
				} else if(pack->data[0] == 6) {
					openmvmode = blob_mode;
				} else {
					openmvmode = atage_mode;		//默认标签模式
				} 
				PZStudio_Ack(PZStudio_ChangeMode, 1);
				break;
			}
			case PZStudio_ChangeMode_Sub: {	//切换前mv为--模式	常规:04/二维码:01/颜色定位:02/循线:03/特殊标志:05
				if(pack->data[0] == 1) {
					sub_openmvmode = atage_mode;
				} else if(pack->data[0] == 2) {
					sub_openmvmode = blob_mode;
				} else {
					sub_openmvmode = atage_mode;		//默认标签模式
				} 
				PZStudio_Ack(PZStudio_ChangeMode_Sub, 1);
				break;
			}
			case PZStudio_TakeOff: {	//起飞--cm
				uint16_t height = (pack->data[0] << 8) | pack->data[1];
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 1;		
				msg.params[0] = (double)height / 100;
				current_position_z = height;
				SendMsgToMode( msg, 1 );
				break;
			}	
			case PZStudio_Landing: {	//普通降落 速度--
				uint16_t speed = (pack->data[0] << 8) | pack->data[1];
				openmvmode = atage_mode;
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 2;		
				msg.params[0] = speed;
				SendMsgToMode( msg, 1 );
				current_position_z = 0;
				break;
			}
			case PZStudio_AtageLanding: {	//定点降落 速度--
				uint16_t speed = (pack->data[0] << 8) | pack->data[1];
				openmvmode = atage_mode;
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 10;		
				msg.params[0] = speed;
				SendMsgToMode( msg, 1 );
				current_position_z = 0;
				break;
			}
			case PZStudio_Rotate: {		//顺时针/逆时针 旋转 -- 度
				uint8_t div = pack->data[0];
				uint16_t temp = (pack->data[1] << 8) | pack->data[2];
				double yaw = degree2rad((double)temp);
				
				if(div == 1)
					Attitude_Control_set_Target_YawRelative(-yaw);
				else if(div == 2)
					Attitude_Control_set_Target_YawRelative(yaw);
				else 
					break;
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 3;		
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_Speed: {		//设置飞行速度--
				flyspeed = (pack->data[0] << 8) | pack->data[1];
				PZStudio_Ack(PZStudio_Speed, 1);
				break;
			}
			case PZStudio_RGB: {		//设置飞机大灯RGB	
				setLedManualCtrl(pack->data[3], pack->data[4], pack->data[5], false, 0 );
				PZStudio_Ack(PZStudio_RGB, 1);
				break;
			}
			case PZStudio_VirtualRC: {	//键盘/虚拟双摇杆连续遥控（流式无回包，350ms超时自动悬停）
				int8_t fwd_pct  = (int8_t)pack->data[0];
				int8_t left_pct = (int8_t)pack->data[1];
				int8_t up_pct   = (int8_t)pack->data[2];
				int8_t yaw_pct  = (int8_t)pack->data[3];
				uint8_t max_xy  = pack->data[4];
				uint8_t max_z   = pack->data[5];
				uint8_t max_yaw = pack->data[6];
				uint8_t flags   = pack->data[7];

				if( !(flags & 0x01) )
				{
					PZStudio_ResetVirtualRC();
					break;
				}

				if( fwd_pct > 100 ) fwd_pct = 100;
				else if( fwd_pct < -100 ) fwd_pct = -100;
				if( left_pct > 100 ) left_pct = 100;
				else if( left_pct < -100 ) left_pct = -100;
				if( up_pct > 100 ) up_pct = 100;
				else if( up_pct < -100 ) up_pct = -100;
				if( yaw_pct > 100 ) yaw_pct = 100;
				else if( yaw_pct < -100 ) yaw_pct = -100;

				double v_xy_lim  = (max_xy >= 20 && max_xy <= 120) ? (double)max_xy : 65.0;
				double v_z_lim   = (max_z  >= 20 && max_z  <= 80)  ? (double)max_z  : 45.0;
				double yaw_lim_d = (max_yaw >= 20 && max_yaw <= 90) ? (double)max_yaw : 50.0;

				// 水平斜飞矢量归一化，避免同时按 前+左 合成速度超 1.414x
				double fx = (double)fwd_pct * 0.01;
				double ly = (double)left_pct * 0.01;
				double xy_norm = safe_sqrt(fx * fx + ly * ly);
				if( xy_norm > 1.0 )
				{
					fx /= xy_norm;
					ly /= xy_norm;
				}

				bool was_active = vrcActive;
				vrcVxFwd   = fx * v_xy_lim;
				vrcVyLeft  = ly * v_xy_lim;
				vrcVzUp    = ((double)up_pct * 0.01) * v_z_lim;
				vrcYawRadS = degree2rad(((double)yaw_pct * 0.01) * yaw_lim_d);
				vrcLastTime = TIME::now();
				vrcActive = true;

				if( !was_active )
				{
					ModeMsg msg;
					msg.cmd_type = 3;
					msg.cmd = 16;
					SendMsgToMode( msg, 0.02 );
				}
				break;
			}
			case PZStudio_WayPoint_1: {	//向 前/后/左/右/上/下 飞 -- cm
				uint8_t div = pack->data[0];	//前:03/后:04/左:05/右:06/上:01/下:02
				uint16_t distance = (pack->data[1] << 8) | pack->data[2];
				
				Position_Sensor gps_sensor;
				do {
					os_delay(0.01);
					GetPositionSensor( 15, &gps_sensor );
				} while(gps_sensor.data.available != true);
				current_position_z = gps_sensor.data.position.z;
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 4;		
				msg.params[0] = div;
				if(div == 1) {
					//msg.params[1] = gps_sensor.data.position.z + distance;
					msg.params[1] = current_position_z + distance;
					current_position_z = msg.params[1];
				} else if(div == 2) {
					//msg.params[1] = gps_sensor.data.position.z - distance;
					msg.params[1] = current_position_z - distance;
					current_position_z = msg.params[1];
				} else {
					msg.params[1] = distance;
				}
				msg.params[2] = flyspeed;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_WayPoint_2: {	//向 前/后  左/右  上/下 飞 -- cm
				uint8_t div_x = pack->data[0];		//前:01/后:02
				uint16_t distance_x = (pack->data[1] << 8) | pack->data[2];
				uint8_t div_y = pack->data[3];		//左:01/右:02
				uint16_t distance_y = (pack->data[4] << 8) | pack->data[5];
				uint8_t div_z = pack->data[6];		//上:01/下:02
				uint16_t height = (pack->data[7] << 8) | pack->data[8];
				
//				Position_Sensor gps_sensor;
//				do {
//					os_delay(0.01);
//					GetPositionSensor( 15, &gps_sensor );
//				} while(gps_sensor.data.available != true);
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 5;	
				msg.params[0] = flyspeed;	
				msg.params[1] = div_x;
				msg.params[2] = distance_x;
				msg.params[3] = div_y;
				msg.params[4] = distance_y;
				msg.params[5] = div_z;
				msg.params[6] = height;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_WayPoint_3: {	//向 前/后/左/右/上/下 飞 -- *0.01秒
				uint8_t div = pack->data[0];		//前:31/后:32/左:33/右:34/上:35/下:36
				uint16_t time = (pack->data[1] << 8) | pack->data[2];
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 6;	
				msg.params[0] = flyspeed;	
				msg.params[1] = div;
				msg.params[2] = time;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_FlyAtage: {	//飞向--号标签 高度 -- cm
				uint16_t tag_id = (pack->data[0] << 8) | pack->data[1];
				uint8_t height = pack->data[2];
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 9;	
				msg.params[0] = flyspeed;	
				msg.params[1] = tag_id;
				msg.params[2] = height;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_SetAtageID: {	//设置编程台定点标签
				uint64_t tag_id = pack->data[0];
			
				UpdateParam( "mv_atage_id", tag_id );
				PZStudio_Ack(PZStudio_SetAtageID, 1);
				break;
			}
			case PZStudio_AtageOffset: {	//二维码偏移校准
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 11;		
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_lock: {			//停止电机
				ModeMsg msg;
				msg.cmd = 12;
				msg.cmd_type = 3;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_AtageOffset_xy: {		//二维码校准偏移
				uint8_t *buff;
				float mv_offset_x;
				buff = (uint8_t *)&mv_offset_x;
				buff[0] = pack->data[3];
				buff[1] = pack->data[2];
				buff[2] = pack->data[1];
				buff[3] = pack->data[0];
				float mv_offset_y;
				buff = (uint8_t *)&mv_offset_y;
				buff[0] = pack->data[7];
				buff[1] = pack->data[6];
				buff[2] = pack->data[5];
				buff[3] = pack->data[4];
				
				uint64_t sumX = *(uint64_t*)&mv_offset_x;
				uint64_t sumY = *(uint64_t*)&mv_offset_y;
				UpdateParam( "mv_offset_x_100", sumX);
				UpdateParam( "mv_offset_y_100", sumY);
				
				PZStudio_Ack(PZStudio_AtageOffset_xy, 1);
				break;
			}
			case PZStudio_DisOffset_xy: {
				float distance_ratio_step = 0.05f;	//误差步进
				
				//读取模式配置
				ModeFuncCfg MFunc_cfg;
				ReadParamGroup( "MFunc", (uint64_t*)&MFunc_cfg, 0 );
				float openmv_distance_ratio_x = MFunc_cfg.openmv_distance_ratio_x[0];
				float openmv_distance_ratio_y = MFunc_cfg.openmv_distance_ratio_y[0];
				
				if(pack->data[0] == 1) {	//前后方向
					if(pack->data[1] == 1) {		//偏长
						openmv_distance_ratio_x += distance_ratio_step;
					} else if(pack->data[1] == 2) {	//偏短
						openmv_distance_ratio_x -= distance_ratio_step;
					}
					uint64_t sumX = *(uint64_t*)&openmv_distance_ratio_x;
					UpdateParam( "mv_dis_ratioX", sumX);
				} 
				else if(pack->data[0] == 2) {	//左右方向
					if(pack->data[1] == 1) {		//偏长
						openmv_distance_ratio_y += distance_ratio_step;
					} else if(pack->data[1] == 2) {	//偏短
						openmv_distance_ratio_y -= distance_ratio_step;
					}
					uint64_t sumY = *(uint64_t*)&openmv_distance_ratio_y;
					UpdateParam( "mv_dis_ratioY", sumY);
				}
					
				PZStudio_Ack(PZStudio_DisOffset_xy, 1);
				break;
			}
			case PZStudio_SetTakeOffHeight: {
				uint16_t height = (pack->data[1] << 8) | pack->data[0];
				float mv_takeoff_alt = (float)height * 0.01;
				
				uint64_t sum = *(uint64_t*)&mv_takeoff_alt;
				UpdateParam( "mv_takeoff_alt", sum );
				PZStudio_Ack(PZStudio_SetTakeOffHeight, 1);
				break;
			}
			case PZStudio_ServerAngle: {
				uint16_t angle = (pack->data[1] << 8) | pack->data[0];
				
				if(angle >= 0 && angle <= 180) {
					IRServo_ControlServo((uint8_t)angle);
				}
				
				PZStudio_Ack(PZStudio_ServerAngle, 1);
				break;
			}
			case PZStudio_Send_IRData: {
				IRServo_IRData(pack->data, 4);
				
				PZStudio_Ack(PZStudio_Send_IRData, 1);
				break;
			}
			case PZStudio_Goto_Altitude: {		//定点当前位置高度
				uint8_t *buff;
				float altitude;
				buff = (uint8_t *)&altitude;
				buff[0] = pack->data[3];
				buff[1] = pack->data[2];
				buff[2] = pack->data[1];
				buff[3] = pack->data[0];
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 13;	
				msg.params[0] = altitude;	
				current_position_z = altitude;
				SendMsgToMode( msg, 1 );
				
				break;
			}
			case PZStudio_Flip: {			//空中翻滚（默认 0x01=后空翻，0x02=前空翻，0x03=左空翻，0x04=右空翻）
				uint8_t flip_dir = pack->data[0];
				if( flip_dir < 1 || flip_dir > 4 )
					flip_dir = 1;
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 14;
				msg.params[0] = flip_dir;
				SendMsgToMode( msg, 1 );
				break;
			}
			case PZStudio_Stunt: {			//连续轨迹特技（data[0]=类型1..6, data[1]=方向, data[2..3]=参数1, data[4..5]=参数2, data[6..7]=速度cm/s可选）
				uint8_t stunt_type = pack->data[0];
				uint8_t stunt_dir  = pack->data[1];
				uint16_t param1    = (pack->data[2] << 8) | pack->data[3];
				uint16_t param2    = (pack->data[4] << 8) | pack->data[5];
				uint16_t req_speed = (pack->data[6] << 8) | pack->data[7];
				if( stunt_type < 1 || stunt_type > 6 )
				{
					PZStudio_Ack(PZStudio_Stunt, 1);
					break;
				}
				
				ModeMsg msg;
				msg.cmd_type = 3;
				msg.cmd = 15;
				msg.params[0] = stunt_type;
				msg.params[1] = stunt_dir;
				msg.params[2] = param1;
				msg.params[3] = param2;
				msg.params[4] = (req_speed > 0) ? (double)req_speed : (double)flyspeed;
				SendMsgToMode( msg, 1 );
				// 发送 status=0x02 表示飞控支持 0x2A 连续轨迹特技并已接收进入 50Hz 跟踪（旧固件仅回通用 0x00 而不回 0x02）
				PZStudio_Ack(PZStudio_Stunt, 2);
				break;
			}
		}
	}
}



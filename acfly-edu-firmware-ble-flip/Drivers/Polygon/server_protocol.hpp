#ifndef SERVER_PROTOCOL_H
#define SERVER_PROTOCOL_H

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#include "mycrc16.hpp"
#include "frame.hpp"




#define SER_PRO_RECV_BUF_LEN  (3*1024)
#define SER_PRO_FRAME_BUFSIZE 4096
#define SER_PRO_SEND_BUF_LEN  1024
#define SER_RECV_BUF_LEN      2048


#define HEAD_LEN              8
#define CHECK_NUM_LEN         2
#define OTA_MD5_LEN           16




#define OTA_FIRMWARE_TYPE_CAR      (1)
#define OTA_FIRMWARE_TYPE_BLOCK    (2)
#define OTA_FIRMWARE_TYPE_PZDUINO  (3)
#define OTA_FIRMWARE_TYPE_CVB      (4)
#define OTA_FIRMWARE_TYPE_DKL      (5)
#define OTA_FIRMWARE_TYPE_EXT_MOD  (6) //外部模块
#define OTA_FIRMWARE_TYPE_TEST_BRD (7) //考级板
#define OTA_FIRMWARE_TX_FILY_BRD   (8) //考级板





/* 固件类型，这里定义为积木端 */
#define OTA_FIRMWARE_TYPE     OTA_FIRMWARE_TX_FILY_BRD
#define OTA_FIRMWARE_VERSION 1.0f
#define OTA_HARDWARE_VERSION 1.0f

/******************************** ota相关的结构体 ************************************/

/***************************** ota相关的结构体 *************************************/






#ifdef __cplusplus
extern "C"{
#endif



	typedef enum {
		NO_DEV_LINK = 0,
		BLOCK_LINK,
		APP_LINK,
		ACTIVATE_LINK,
		RC_LINK,
	}Ser_Link_Dev_t;





	typedef struct{
		uint16_t time_out;
		uint8_t is_ota_pack;   /* 当前是什么类型的报文 */
		/* 获取身份信息 */
		uint8_t identity_info;
		/* 设备名字 */
		char *name;
		/* 设备名字长度 */
		uint8_t dev_name_len;
		/* 电池的电量百分比 */
		int16_t bat_val;
	}Ser_Pro_Assist_t;





	typedef struct{
		Ser_Link_Dev_t link_dev;
		uint32_t link_time;
	}Ser_Pro_Link_t;






	typedef enum{
		SER_ACK_OK = 0,
		SER_ACK_CRC_ERROR,
		SER_ACK_MAX,
	}Ser_Pro_Ack_t;





	typedef struct{
		uint16_t msg_len;
		union{
			uint32_t p_ver; 
			float p_ver_f;
		};
	}Ser_Pro_Head_t;





	typedef struct{
		uint8_t pack_type;
		uint8_t pack_ord;
		Ser_Pro_Ack_t ack_type;
	}Ser_Pro_Msg_t;




	typedef enum {
		SER_IDLE=0,    /* 空闲状态 */
		SER_lINK,      /* 连接状态 */
		SER_ACTION,    /* 动作指令状态 */
		SER_SETTING,   /* 设置指令状态 */
		SER_FACTORY,   /* 出厂设置 */
		SER_OTA,       /* OTA升级*/
	}Ser_Pro_Stete_t;





	typedef struct{
		//Ser_Pro_Stete_t  status;
		Ser_Pro_Head_t   head;
		Ser_Pro_Msg_t    msg;
		uint8_t *        recv_buf;
		uint16_t         recv_buf_len;
		uint16_t         recv_len;
		uint8_t *        send_buf;
		uint16_t         send_buf_len;
		uint16_t         send_len;	
		uint16_t         crc16_num;
		Ser_Pro_Assist_t assist;
		Ser_Pro_Link_t   link;
		uint8_t mode;
		/* 底层接口发送函数 */
		int (*send_fun)(uint8_t*,int);
		/* 底层接口接收函数 */
		int (*recv_fun)(void);
	}Server_Potocal_t;

	
	int server_pro_send(uint8_t* data,int len);
	//int Ser_Potocal_Init(Server_Potocal_t *protocal,FRAME_VALIDATE proc_cb);
	int Ser_Potocal_Init(Server_Potocal_t *protocal,FRAME_VALIDATE proc_cb,uint8_t car_modle);
	void Ser_Potocal_Deinit(Server_Potocal_t *protocal);
	int server_pro_recv(void);
	int Ser_Pro_send_ack(Server_Potocal_t* potocal);
	//int Ser_Pro_Ota_Ack(Server_Potocal_t* potocal);
	int check_md5_num(uint8_t *md5_num1,uint8_t *md5_num2);
	void Ser_Protocol_Deinit_Ble(void);
	void Ser_Protocol_Deinit_Wifi(void);



#ifdef __cplusplus
} 
#endif


#endif


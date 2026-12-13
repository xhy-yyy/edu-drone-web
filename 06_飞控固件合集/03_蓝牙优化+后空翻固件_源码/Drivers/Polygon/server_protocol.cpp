#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "polygon.hpp"
#include "drv_Uart7.hpp"

static uint8_t *recv_buf = NULL;
static uint8_t *send_buf = NULL;


FrameBufferStr ser_pro_recv_frame;

/* 正常模式的发送函数 */
int server_pro_send(uint8_t* data,int len){
	/* 将协议贞发送出去 */
    return Write_Uart7(data, len, -1, -1);
}





/* 编队模式接收函数 */
int server_pro_recv(void){
	int len = 0;//Msg_Queue_Dequeue_Lock(&Msg_Queue,recv_buf,SER_RECV_BUF_LEN);
	/* 将收到的数据压入到贞管理缓存 */
	Append_Frame_Buffer(&ser_pro_recv_frame,recv_buf,len);
	return 0;
}


/* 编队模式的发送函数 */
int organize_pro_send(uint8_t* data,int len){
	return 0;//teams_sock_send(data,len);
}


/* 编队模式的接收函数 */
int organize_pro_recv(void){
	//ssize_t len = teams_sock_recv(recv_buf,SER_RECV_BUF_LEN);
	//printf("recv len = %d\r\n",len);
	//Append_Frame_Buffer(&ser_pro_recv_frame,recv_buf,len);
	return 0;
}


/* 群升模式的发送函数 */
int ota_pro_send(uint8_t* data,int len){
	//printf("sock send\r\n");
	//return ota_sock_send(data,len);
	return 0;
}


/* 群升模式的接收函数 */
int ota_pro_recv(void){
	//ssize_t len = ota_sock_recv(recv_buf,SER_RECV_BUF_LEN);
	//printf("recv len = %d\r\n",len);
	//Append_Frame_Buffer(&ser_pro_recv_frame,recv_buf,len);
	return 0;
}



//static int Ota_Potocal_Init(Ota_Potocal_t *protocal){
//	float version = 0.0f;
//	if(protocal==NULL){
////		printf("protocal == NULL\r\n");
//		return -1;
//	}	
//	/* 协议头部 */
//	protocal->head.msg_len = 0;
//	version = OTA_FIRMWARE_VERSION;
//	memcpy((void*)&protocal->head.f_ver,(void*)&version,4);
//	version = OTA_HARDWARE_VERSION;
//	memcpy((void*)&protocal->head.h_ver,(void*)&version,4);
//		
//	protocal->head.last_id = 0xff;
//	protocal->head.id	   = 0; 
//	/* 报文内容 */
//	protocal->firm_type 	= NONE_TYPE;
//	protocal->firm_all_len	= 0;
//	memset(protocal->md5_num, 0, OTA_MD5_LEN);
//	memset(protocal->recv_md5_num, 0, OTA_MD5_LEN);
//		
//	protocal->firm_pack_num   = 0;
//	protocal->recv_pack_num   = 0;
//	protocal->last_serial_num = 0xffff;
//	
//	protocal->serial_num	  = 0;	 
//	protocal->firm_data_len   = 0;
//	protocal->recv_firm_len   = 0;
//	protocal->update_handle   = 0;
//	protocal->update_partition = NULL;
//	protocal->assist.update_start = 0;
//	protocal->assist.update_ready = 0;
//	mbedtls_md5_init(&(protocal->assist.ctx));
//	return 0;
//}





//car_modle,小车的编队模式
int Ser_Potocal_Init(Server_Potocal_t *protocal,FRAME_VALIDATE proc_cb,uint8_t car_modle){
//	printf("car_modle = %d\r\n",car_modle);
//	conn_dev_name_t dev_name;
	uint32_t support_version = 0;
	//protocal->status = SER_IDLE;
	protocal->link.link_dev = NO_DEV_LINK;
	protocal->link.link_time = 0;
	protocal->head.msg_len = 0;
	protocal->head.p_ver_f = 1.0f;
	protocal->msg.pack_ord = 0;
	protocal->msg.pack_type = 0;
	protocal->msg.ack_type = SER_ACK_OK;
	protocal->crc16_num = 0x00;
	protocal->recv_buf_len = SER_PRO_RECV_BUF_LEN;
	/* 获取设备名字 */
	protocal->mode = car_modle;
//	memset(&dev_name,0,sizeof(conn_dev_name_t));
//	Get_Ble_Master_Name(&dev_name);
//	if( 0 < dev_name.name_len && dev_name.name_len <= 33){
//		protocal->assist.dev_name_len = dev_name.name_len;
//		protocal->assist.name = malloc(protocal->assist.dev_name_len+1);
//		memset(protocal->assist.name,0,protocal->assist.dev_name_len+1);
//		memcpy(protocal->assist.name,dev_name.name,protocal->assist.dev_name_len);
//	}else{
		//char *name[16];
		protocal->assist.dev_name_len = 16;
		protocal->assist.name = new char[17];  
		memset(protocal->assist.name,0,17);
		//memcpy(protocal->assist.name,name,16);
//	}
	//printf("name len = %d,name %s\r\n",protocal->assist.dev_name_len,protocal->assist.name);
	/* 分配空间用于底层协议的接收 */
	recv_buf = (uint8_t*)new uint8_t[SER_RECV_BUF_LEN];
	if(recv_buf == NULL){
		return -1;
	}
	
	/* 分配空间用于底层协议的接收 */
	send_buf = (uint8_t*)new uint8_t[SER_PRO_SEND_BUF_LEN+128];
	if(send_buf == NULL){
		delete[] recv_buf;
		return -1;
	}
	
	protocal->recv_buf=(uint8_t*)new uint8_t[protocal->recv_buf_len];
	if(protocal->recv_buf == NULL){
		return -1;
	}
	protocal->send_buf_len = SER_PRO_SEND_BUF_LEN;
	protocal->send_len = 0;
	protocal->send_buf = (uint8_t*)new uint8_t[protocal->send_buf_len];
	if(protocal->send_buf == NULL){
		delete[] protocal->recv_buf;
		return -2;
	}
//	if(Ota_Potocal_Init(&protocal->ota)<0){
//		return -1;
//	}
	#if 0
	/* 获取小车版本的身份信息 */
	Get_Sys_Support_Equipment(&support_version);
	if((support_version >> 30 & 0x03) != 0){
		/* 小车机构板 */
		protocal->assist.identity_info = 1;
	}else{
		/* 小车家庭版 */
		protocal->assist.identity_info = 0;
	}
	#endif
	protocal->assist.identity_info = 11;//身份信息
	Init_Frame_Buffer(&ser_pro_recv_frame,SER_PRO_FRAME_BUFSIZE,proc_cb);
	if(car_modle == 1){
		/* 编队模式 */
		protocal->send_fun = organize_pro_send;
		protocal->recv_fun = organize_pro_recv;
	}else if(car_modle == 2){
		protocal->send_fun = ota_pro_send;
		protocal->recv_fun = ota_pro_recv;
	}else{
		/* 正常模式 */
		protocal->send_fun = server_pro_send;
		protocal->recv_fun = server_pro_recv;
	}
	return 0;
}







void Ser_Potocal_Deinit(Server_Potocal_t *protocal){
	delete[] (protocal->send_buf);
	delete[] (protocal->recv_buf);
	delete[] (recv_buf);
	delete[] (send_buf);
	Deinit_Frame_Buffer(&ser_pro_recv_frame);
}




                                                 


/* 非ota 报文响应 */
int Ser_Pro_send_ack(Server_Potocal_t* potocal){
	/* 明文长度 */
	int plaintext_len = potocal->send_len+3;
	uint16_t data_len = Pot_Aes_Ecb_Data_len(plaintext_len+2);
	uint8_t *encrypt_data = (uint8_t *)new uint8_t[data_len];
	
	if(encrypt_data == NULL){
		return -1;
	}
	uint8_t *tmp_data = (uint8_t *)new uint8_t[plaintext_len+2];
	if(tmp_data == NULL){
		delete[](encrypt_data);
		return -2;
	}
	memset(tmp_data,0,plaintext_len+2);
	memset(encrypt_data,0,data_len);
	/* 对报文主体进行加密 */
	int buff_cnt=0;
	send_buf[buff_cnt++] = 0xa5;
	send_buf[buff_cnt++] = 0x5a;
	send_buf[buff_cnt++] = (data_len>>8)&0xff;
	send_buf[buff_cnt++] = (data_len&0xff);
	memcpy(send_buf+buff_cnt, &(potocal->head.p_ver),4);
	buff_cnt+=4;
	tmp_data[0] = (plaintext_len>>8) & 0xff;
	tmp_data[1] = plaintext_len & 0xff;
	tmp_data[2] = potocal->msg.pack_type;
	tmp_data[3] = potocal->msg.pack_ord;
	tmp_data[4] = potocal->msg.ack_type;
	if(potocal->send_len>0){
		memcpy(tmp_data+5, potocal->send_buf,potocal->send_len);
		//potocal->send_len = 0;
	}
	Pot_Aes_Ecb_Encrypt(tmp_data,plaintext_len+2,encrypt_data);
	potocal->send_len = 0;
	/* copy 加密后的报文主体 */
	memcpy(send_buf+buff_cnt,encrypt_data,data_len);
	buff_cnt+=data_len;
	/* 生成校验码 */
	uint16_t crc_num = my_crc16(send_buf,buff_cnt,1);
	send_buf[buff_cnt++] = (crc_num>>8)&0xff;
	send_buf[buff_cnt++] = (crc_num&0xff);
	delete[](tmp_data);
	delete[](encrypt_data);
	//data_check_tmp_fun(send_buf,buff_cnt);
	//data_check_tmp_fun1(send_buf,buff_cnt);
	
	//return  server_pro_send(send_buf,buff_cnt);
	return potocal->send_fun(send_buf,buff_cnt);
}


/* ota 报文响应 */
//int Ser_Pro_Ota_Ack(Server_Potocal_t* potocal){
//	/* ota 头部信息长度 */
//	uint16_t ota_head_len = sizeof(potocal->ota.head.f_ver) + sizeof(potocal->ota.head.h_ver) + sizeof(potocal->ota.head.id);
//	uint16_t plaintext_len = potocal->send_len+3+ota_head_len;
//	uint16_t data_len = Pot_Aes_Ecb_Data_len(plaintext_len+2);
//	uint8_t *encrypt_data = (uint8_t *)malloc(data_len);
//	if(encrypt_data == NULL){
//		return -1;
//	}
//	uint8_t *tmp_data = (uint8_t *)malloc(plaintext_len+2);
//	if(tmp_data == NULL){
//		free(encrypt_data);
//		return -2;
//	}
//	memset(tmp_data,0,plaintext_len+2);
//	memset(encrypt_data,0,data_len);
//	/* 对报文主体进行加密 */
//	int buff_cnt=0;
//	send_buf[buff_cnt++] = 0xa5;
//	send_buf[buff_cnt++] = 0x5a;
//	send_buf[buff_cnt++] = (data_len>>8)&0xff;
//	send_buf[buff_cnt++] = (data_len&0xff);
//	memcpy(send_buf+buff_cnt, &(potocal->head.p_ver),4);
//	buff_cnt+=4;
//	tmp_data[0] = (plaintext_len>>8)&0xff;
//	tmp_data[1] = (plaintext_len)&0xff;
//	tmp_data[2] = potocal->msg.pack_type;
//	tmp_data[3] = potocal->msg.pack_ord;
//	tmp_data[4] = potocal->msg.ack_type;
//	/* ota 固件版本号 */
//	memcpy(tmp_data+5, (void*)(&potocal->ota.head.f_ver), 4);
//	/* ota 硬件版本号 */
//	memcpy(tmp_data+9, (void*)(&potocal->ota.head.h_ver), 4);
//	/* ota 报文id */
//	tmp_data[13] = potocal->ota.head.id;
//	if(potocal->send_len>0){
//		memcpy(tmp_data+14, potocal->send_buf,potocal->send_len);
//		
//	}
//	Pot_Aes_Ecb_Encrypt(tmp_data,plaintext_len+2,encrypt_data);
//	potocal->send_len = 0;
//	/* copy 加密后的报文主体 */
//	memcpy(send_buf+buff_cnt,encrypt_data,data_len);
//	buff_cnt+=data_len;
//	/* 生成校验码 */
//	uint16_t crc_num = my_crc16(send_buf,buff_cnt,1);
//	send_buf[buff_cnt++] = (crc_num>>8)&0xff;
//	send_buf[buff_cnt++] = (crc_num&0xff);
//	free(tmp_data);
//	free(encrypt_data);
//	return potocal->send_fun(send_buf,buff_cnt);//server_pro_send(send_buf,buff_cnt);
//}



int check_md5_num(uint8_t *md5_num1,uint8_t *md5_num2){
	int zero_cnt =0;
	if(md5_num1 == NULL || md5_num2 == NULL){
		return -1;
	}else{
		for(int i=0; i<16; i++){
			if(md5_num1[i] != md5_num2[i]){
				return 1;
			}
		}
	}
	for(int i=0; i<16; i++){
		if(md5_num2[i] == 0)
			zero_cnt ++;
	}
	if(zero_cnt==16){
		return -1;
	}
	return 0;
}





/* Deinit BLE */

void Ser_Protocol_Deinit_Ble(void){
//	esp_bluedroid_deinit();
//	esp_bluedroid_disable();
//	esp_bt_controller_disable();
//	esp_bt_controller_deinit(); 
}

void Ser_Protocol_Deinit_Wifi(void){
//	wifi_sta_de_initialise();
}







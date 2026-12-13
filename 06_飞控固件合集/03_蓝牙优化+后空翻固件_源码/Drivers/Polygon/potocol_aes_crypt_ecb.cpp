#include "potocol_aes_crypt_ecb.hpp"
#include "AES.hpp"
#include "polygon.hpp"





/* 加密计算长度不足16字节的补足16字节 */
int Pot_Aes_Ecb_Data_len(int len){
	if(len%AES_BLOCK_SIZE!=0)
		return len + (AES_BLOCK_SIZE-len%AES_BLOCK_SIZE);
	return len;
}








/* 报文加密     */
int Pot_Aes_Ecb_Encrypt(uint8_t*input,int in_len,uint8_t*output){
	int data_len = Pot_Aes_Ecb_Data_len(in_len);
	if(input==NULL || output == NULL){
		return -1;
	}
	uint8_t *data = new uint8_t[data_len];
	if(data == NULL){
		return -2;
	}
	memset(data,0,data_len);
	
	memcpy(data ,input,in_len);
	//for(int i=0;i<16; i++){
	//	printf("%d,",data[i]);
	//}
	//printf("\r\ndata_len = %d\r\n",data_len);
	//for(int i=0; i<data_len; i+=16){
		//esp_aes_crypt_ecb(&car_aes_context,ESP_AES_ENCRYPT,data+i,output+i);
		aesEncrypt((uint8_t *)CAR_CRYPT_KEY,CAR_CRYPT_KEY_LEN,data,output,data_len);
	//}
	delete[](data);
	return data_len;
}







/* 报文解密 */
int Pot_Aes_Ecb_Decrypt(uint8_t*input,int in_len,uint8_t*output){
	if(in_len%AES_BLOCK_SIZE!=0 || in_len==0){
		//printf("decode err\r\n");
		return -1;
	}
	if(input==NULL || output == NULL){
		//printf("decode  null\r\n");
		return -2;
	}
	//printf("decode\r\n");
	//for(int i=0; i<in_len; i+=16){
		//esp_aes_crypt_ecb(&car_aes_context,ESP_AES_DECRYPT,input+i,output+i);
	//}
	int ret =0;
	ret = aesDecrypt((uint8_t *)CAR_CRYPT_KEY,CAR_CRYPT_KEY_LEN,input,output,in_len);
	if(ret==0)
		return in_len;
	else
		return -3;
}










